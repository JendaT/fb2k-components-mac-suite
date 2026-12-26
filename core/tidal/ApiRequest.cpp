//
//  ApiRequest.cpp
//

#include "tidal/ApiRequest.h"

#include "common/Numbers.h"
#include "common/Text.h"
#include "common/Url.h"
#include "tidal/ApiUrls.h"
#include "tidal/HTTPResponsePolicy.h"
#include "tidal/TidalLog.h"
#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(tidal)

void RequestGate::acquire(Task granted) {
    {
        const std::lock_guard lock(mutex_);
        if (inUse_ == slots_) {
            waiting_.push_back(std::move(granted));
            return;
        }
        ++inUse_;
    }
    granted();
}

void RequestGate::release() {
    Task next;
    {
        const std::lock_guard lock(mutex_);
        if (waiting_.empty()) {
            --inUse_;
            return;
        }
        next = std::move(waiting_.front());
        waiting_.erase(waiting_.begin());
    }
    next();
}

int RequestGate::inUse() const {
    const std::lock_guard lock(mutex_);
    return inUse_;
}

ApiContext::ApiContext(ApiServices s)
    : services(std::move(s)), waits(services.executor->makeLane("com.foobar2000.tidal.waits", Priority::Utility)) {}

std::shared_ptr<const Session> ApiContext::session() const {
    const std::lock_guard lock(mutex_);
    return session_;
}

void ApiContext::setSession(std::optional<Session> session) {
    auto next = session ? std::make_shared<const Session>(*std::move(session)) : nullptr;
    const std::lock_guard lock(mutex_);
    session_.swap(next);
}

RefreshHandler ApiContext::refreshHandler() const {
    const std::lock_guard lock(mutex_);
    return refreshHandler_;
}

void ApiContext::setRefreshHandler(RefreshHandler handler) {
    const std::lock_guard lock(mutex_);
    refreshHandler_.swap(handler);
}

AlbumNoter ApiContext::albumNoter() const {
    const std::lock_guard lock(mutex_);
    return albumNoter_;
}

void ApiContext::setAlbumNoter(AlbumNoter noter) {
    const std::lock_guard lock(mutex_);
    albumNoter_.swap(noter);
}

void ApiContext::send(HttpRequest request, CancelToken cancel, HttpDone done) {
    request.idleTimeout = std::chrono::seconds(30);
    request.totalTimeout = std::chrono::seconds(60);
    std::uint64_t number = 0;
    {
        const std::lock_guard lock(mutex_);
        if (!closed_) {
            number = ++lastSent_;
            onTheWire_.emplace(number, cancel);
        }
    }
    if (number == 0) {
        services.executor->post(Priority::Utility, [done = std::move(done)] { done(Error{ErrorKind::Cancelled, 0, "cancelled"}); });
        return;
    }
    services.http->send(std::move(request), std::move(cancel),
                        [self = shared_from_this(), number, done = std::move(done)](Result<HttpResponse> response) {
                            {
                                const std::lock_guard lock(self->mutex_);
                                self->onTheWire_.erase(number);
                            }
                            done(std::move(response));
                        });
}

void ApiContext::close() {
    const std::lock_guard lock(mutex_);
    closed_ = true;
    for (const auto &[number, cancel] : onTheWire_) cancel.cancel();
}

Failure cancelledFailure() { return {ErrorCode::Cancelled, "Cancelled"}; }

std::optional<Json> objectIn(const Bytes &body) {
    auto json = parseJson({reinterpret_cast<const char *>(body.data()), body.size()});
    if (!json || !json.value().asObject()) return std::nullopt;
    return std::move(json.value());
}

namespace {

void setHeader(Headers &headers, const std::string &name, std::string value) {
    const auto found = std::ranges::find_if(headers, [&](const auto &h) { return text::equalsAsciiCase(h.first, name); });
    if (found == headers.end()) headers.emplace_back(name, std::move(value));
    else found->second = std::move(value);
}

/// Method, host and path. Query strings can carry signed-URL tokens.
std::string shownRequest(const ApiCall &call) {
    const auto parts = url::splitLikeNSURL(call.url);
    if (!parts) return call.method + " ?";
    return call.method + " " + (parts->host.empty() ? "?" : parts->host) + url::decode(parts->path).value_or("");
}

struct TaskOnTheWire final : CancellableTask {
    explicit TaskOnTheWire(CancelToken t) : token(std::move(t)) {}
    void cancel() override { token.cancel(); }
    CancelToken token;
};

/// Holds its slot over all attempts and gives it back once, however the
/// request ends. The handle decides that, and that the caller's completion
/// runs once: every path ends in end(), and only its first call gets through.
class Request : public std::enable_shared_from_this<Request> {
public:
    Request(std::shared_ptr<ApiContext> context, RequestGate &gate, ApiCall call, Done<ApiAnswer> done)
        : context_(std::move(context)), gate_(gate), call_(std::move(call)), done_(std::move(done)) {}

    std::shared_ptr<RequestHandle> start() {
        gate_.acquire([self = shared_from_this()] {
            self->context_->services.executor->post(Priority::Utility, [self] { self->slotAcquired(); });
        });
        return handle_;
    }

private:
    /// A wait before the next attempt. A cancel ends the request at once, so
    /// its slot isn't held until the timer fires, but on another thread: a
    /// completion never runs inside cancel().
    struct Wait final : CancellableTask {
        explicit Wait(std::weak_ptr<Request> r) : request(std::move(r)) {}
        void cancel() override {
            if (const auto r = request.lock()) {
                r->context_->services.executor->post(Priority::Utility, [r] { r->fail(cancelledFailure()); });
            }
        }
        std::weak_ptr<Request> request;
    };

    void end(const ApiAnswer *answer, const std::optional<Failure> &failure) {
        const RequestEnding ending = handle_->finish();
        if (ending.releaseSlot) gate_.release();
        if (!ending.deliver) return;
        const auto done = std::exchange(done_, nullptr);
        if (ending.asCancelled) done(nullptr, cancelledFailure());
        else done(answer, failure);
    }
    void fail(Failure failure) { end(nullptr, std::move(failure)); }

    void slotAcquired() {
        // Cancelled while queued: the slot goes straight back, nothing is sent.
        if (!handle_->slotAcquired()) return fail(cancelledFailure());
        const double delay = context_->services.limiter->currentDelay(context_->now());
        if (delay > 0) wait(delay, false, 0);
        else attempt(false, 0);
    }

    void wait(double seconds, bool isRetry, std::int64_t attempt) {
        if (!handle_->beginAttempt(std::make_shared<Wait>(weak_from_this()))) return fail(cancelledFailure());
        // The task owns its own token: nobody takes the timer back. After a
        // cancel it ends the request a second time, which the handle ignores.
        const auto token = std::make_shared<TimerToken>();
        *token = context_->waits->after(Millis(num::toInt64(std::ceil(seconds * 1000))),
                                        [self = shared_from_this(), token, isRetry, attempt] {
                                            self->context_->services.executor->post(
                                                Priority::Utility, [self, isRetry, attempt] { self->attempt(isRetry, attempt); });
                                        });
    }

    /// `isRetry` tracks the one refresh after a 401; `attempt` counts bounded
    /// transport retries from 0. They are independent: a refreshed token
    /// starts its transport budget over.
    ///
    /// Every attempt starts here -- the first, a retry after its backoff, a
    /// replay after either token refresh -- so a cancel stops the request at
    /// the next one.
    void attempt(bool isRetry, std::int64_t attempt) {
        if (handle_->isCancelled()) return fail(cancelledFailure());

        // Token and country must come from the same session, which may be
        // swapped meanwhile.
        const auto session = context_->session();
        if (!session || !session->isValid(context_->now())) {
            const RefreshHandler refresh = context_->refreshHandler();
            if (isRetry || !session || session->refreshToken.empty() || !refresh) {
                return fail({ErrorCode::NotAuthenticated, "Not authenticated"});
            }
            logDebug("Session expired, attempting token refresh before request");
            return refreshed(refresh, false, "Not authenticated");
        }

        logDebug("API request: " + shownRequest(call_) + " (countryCode=" + session->countryCode.value_or("(nil)") + ")");

        HttpRequest request{.method = call_.method, .url = call_.url, .headers = {}, .body = {}};
        request.headers = {{"Authorization", "Bearer " + session->accessToken}, {"Accept", "application/json"}};
        for (const auto &[name, value] : call_.headers) setHeader(request.headers, name, value);
        if (session->countryCode) request.url = withCountryCode(std::move(request.url), *session->countryCode);
        if (call_.form) {
            // The v1 endpoints bind request parameters rather than reading a
            // JSON body: with JSON the playlist is created untitled and adding
            // items answers 400.
            const std::string body = formBody(*call_.form);
            setHeader(request.headers, "Content-Type", "application/x-www-form-urlencoded");
            request.body.assign(body.begin(), body.end());
        }

        const CancelToken cancel;
        if (!handle_->beginAttempt(std::make_shared<TaskOnTheWire>(cancel))) return fail(cancelledFailure());
        context_->send(std::move(request), cancel, [self = shared_from_this(), isRetry, attempt](Result<HttpResponse> response) {
            self->arrived(response, isRetry, attempt);
        });
    }

    void refreshed(const RefreshHandler &refresh, bool force, const char *otherwise) {
        refresh(force, [self = shared_from_this(), otherwise](bool succeeded) {
            if (succeeded) self->attempt(true, 0);
            else self->fail({ErrorCode::NotAuthenticated, otherwise});
        });
    }

    /// Without the bounded retries every transient blip reached the decoder as
    /// an error that foobar2000 reads as a broken file and skips.
    void retry(double delay, bool isRetry, std::int64_t attempt) {
        logDebug("Retrying " + shownRequest(call_) + " in " + num::fixed(delay, 1) + "s (attempt " + std::to_string(attempt + 2) +
                 " of " + std::to_string(kMaxRequestAttempts) + ")");
        wait(delay, isRetry, attempt + 1);
    }

    void arrived(const Result<HttpResponse> &result, bool isRetry, std::int64_t attempt) {
        // Cancelled on the wire is final and never retried: either this request
        // was cancelled, or the program quits.
        if (!result && result.error().kind == ErrorKind::Cancelled) {
            return fail(handle_->isCancelled() ? cancelledFailure() : Failure{ErrorCode::NetworkFailure, result.error().message});
        }
        // Cancelled after the answer arrived: no retry, refresh or parse.
        if (handle_->isCancelled()) return fail(cancelledFailure());

        if (!result) {
            const Error &error = result.error();
            if (shouldRetry(call_.method, attempt, true, 0)) return retry(retryDelay(attempt, -1), isRetry, attempt);
            return fail({.code = ErrorCode::NetworkFailure, .message = error.message,
                         .timedOut = error.kind == ErrorKind::Timeout, .transportCode = error.code});
        }

        const HttpResponse &response = result.value();
        const HTTPDecision decision =
            decideResponse(response.status, header(response.headers, "Retry-After"), isRetry, errorBody(response));

        if (decision.action == HTTPAction::RateLimited) {
            const double backoff = context_->services.limiter->recordRateLimitHit(context_->now());
            const double retryAfter = decision.retryAfterSeconds >= 0 ? decision.retryAfterSeconds : backoff;
            logDebug("Rate limited, retry after " + num::fixed(retryAfter, 1) + "s");
            if (shouldRetry(call_.method, attempt, false, 429)) {
                return retry(retryDelay(attempt, decision.retryAfterSeconds), isRetry, attempt);
            }
            return fail({ErrorCode::RateLimited, "Rate limited, retry after " + num::fixed(retryAfter, 0) + " seconds"});
        }

        if (decision.action == HTTPAction::RetryAuth) {
            const RefreshHandler refresh = context_->refreshHandler();
            if (!refresh) return fail({ErrorCode::NotAuthenticated, "Authentication required"});
            // Forced: the server rejected this token, so a local expiry check
            // would answer "still valid" and the replay would send it again.
            logDebug("Got 401, forcing token refresh and retry");
            return refreshed(refresh, true, "Authentication required");
        }

        if (decision.action == HTTPAction::Fail) {
            if (shouldRetry(call_.method, attempt, false, response.status)) return retry(retryDelay(attempt, -1), isRetry, attempt);
            return fail({decision.errorCode, decision.message});
        }

        context_->services.limiter->recordSuccess();

        ApiAnswer answer{Json::object(), response.headers};
        if (response.status != 204 && !response.body.empty()) {
            auto json = objectIn(response.body);
            if (!json) return fail({ErrorCode::InvalidResponse, "Invalid JSON response"});
            answer.json = *std::move(json);
        }
        end(&answer, std::nullopt);
    }

    /// TIDAL explains itself in the body: {status, subStatus, userMessage}.
    /// Without it a geo-block, a quota and a forbidden mutation all read as
    /// "Subscription required".
    static HTTPErrorBody errorBody(const HttpResponse &response) {
        HTTPErrorBody body;
        if (response.status < 400) return body;
        const auto json = objectIn(response.body);
        if (!json) return body;
        if (const Json *subStatus = json->find("subStatus")) body.subStatus = subStatus->numberAsInt().value_or(0);
        body.userMessage = json->stringOr("userMessage");
        if (body.subStatus != 0 || !body.userMessage.empty()) {
            logInfo(("API " + std::to_string(response.status) + ": subStatus=" + std::to_string(body.subStatus) + " " +
                     body.userMessage).c_str());
        }
        return body;
    }

    const std::shared_ptr<ApiContext> context_;
    RequestGate &gate_;
    const ApiCall call_;
    Done<ApiAnswer> done_;
    const std::shared_ptr<RequestHandle> handle_ = std::make_shared<RequestHandle>();
};

}

std::shared_ptr<RequestHandle> startRequest(std::shared_ptr<ApiContext> context, RequestGate &gate, ApiCall call,
                                            Done<ApiAnswer> done) {
    return std::make_shared<Request>(std::move(context), gate, std::move(call), std::move(done))->start();
}

JL_COMPONENT_END
