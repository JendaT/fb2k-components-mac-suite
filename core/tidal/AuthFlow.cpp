//
//  AuthFlow.cpp
//

#include "tidal/AuthFlow.h"

#include "common/Numbers.h"
#include "common/Url.h"
#include "tidal/TidalLog.h"
#include <algorithm>
#include <cmath>

JL_COMPONENT_BEGIN(tidal)
namespace {

constexpr double kLeastRefreshDelay = 60;
constexpr double kRefreshRetryDelay = 300;

Millis millis(double seconds) {
    constexpr double kCentury = 100.0 * 365 * 24 * 3600;
    return Millis(std::llround(std::clamp(seconds, 0.0, kCentury) * 1000));
}

bool isEmpty(const OptionalText &s) { return !s || s->empty(); }

void info(const std::string &line) { logInfo(line.c_str()); }
void error(const std::string &line) { logError(line.c_str()); }

}

std::shared_ptr<AuthFlow> AuthFlow::make(ApiClient api, std::shared_ptr<Executor> executor, std::shared_ptr<Clock> clock,
                                         std::shared_ptr<SecretStore> secrets, std::shared_ptr<DetailStore> details,
                                         std::shared_ptr<StreamCache> streams, AuthHost host) {
    SessionStore store(std::move(secrets), std::move(details), host.secretPlace);
    std::shared_ptr<AuthFlow> flow(
        new AuthFlow(std::move(api), std::move(executor), std::move(clock), std::move(store), std::move(streams), std::move(host)));
    flow->api_.setRefreshHandler([weak = flow->weak_from_this()](bool force, std::function<void(bool)> done) {
        const auto self = weak.lock();
        if (!self) return done(false);
        self->refresh(force, std::move(done));
    });
    return flow;
}

AuthFlow::AuthFlow(ApiClient api, std::shared_ptr<Executor> executor, std::shared_ptr<Clock> clock, SessionStore store,
                   std::shared_ptr<StreamCache> streams, AuthHost host)
    : api_(std::move(api)), executor_(std::move(executor)), clock_(std::move(clock)), store_(std::move(store)), streams_(std::move(streams)),
      host_(std::move(host)) {}

// MARK: - State

bool AuthFlow::isAuthenticated() const {
    const auto session = this->session();
    return state() == AuthState::Authenticated && session && session->isValid(clock_->wall());
}

// What the UI offers depends on whether there is a session at all, not on
// whether the access token is fresh this second: an expiring token refreshes on
// demand at the next request.
bool AuthFlow::hasSession() const {
    const auto session = this->session();
    return session && !session->refreshToken.empty();
}

RefreshOutcome AuthFlow::lastRefresh() const {
    const std::lock_guard lock(mutex_);
    return lastRefresh_;
}

OptionalText AuthFlow::userCode() const {
    const auto signIn = deviceSignIn();
    return signIn ? std::optional(signIn->userCode) : std::nullopt;
}

OptionalText AuthFlow::verificationUrl() const {
    const auto signIn = deviceSignIn();
    return signIn ? std::optional(signIn->url) : std::nullopt;
}

std::optional<AuthFlow::DeviceSignIn> AuthFlow::deviceSignIn() const {
    const std::lock_guard lock(mutex_);
    return deviceSignIn_;
}

void AuthFlow::setDeviceSignIn(std::optional<DeviceSignIn> signIn) {
    const std::lock_guard lock(mutex_);
    deviceSignIn_ = std::move(signIn);
}

void AuthFlow::setState(AuthState state) {
    if (state_.exchange(state) != state) postChanged();
}

void AuthFlow::postChanged() {
    executor_->postMain([self = shared_from_this()] { self->changed.notify(); });
}

void AuthFlow::onMain(Task task) {
    if (executor_->onMain()) task();
    else executor_->postMain(std::move(task));
}

// MARK: - Session

void AuthFlow::loadStoredSession() {
    auto stored = store_.load(host_.systemCountry, clock_->wall());
    if (!stored) return;
    const Session session = *std::move(stored);
    api_.setSession(session);

    info("TIDAL session: " + std::string(clientLogName(session.clientKind)));
    logDebug("Loaded session: userId=" + session.userId.value_or("(nil)") + ", countryCode=" + session.countryCode.value_or("(nil)"));

    if (!session.needsRefresh(clock_->wall())) {
        setState(AuthState::Authenticated);
        scheduleRefresh();
        logInfo("Loaded stored session");
        return;
    }
    logDebug("Stored token needs refresh");
    refresh(false, [self = shared_from_this()](bool succeeded) {
        if (succeeded) return self->setState(AuthState::Authenticated);  // the next refresh is scheduled
        // Launching offline, or a hiccup inside the refresh window, must not
        // drop a perfectly good refresh token without a retry: every feature
        // would answer "not authenticated" until a restart. A rejected grant is
        // the only thing that genuinely ends the session.
        if (self->lastRefresh().wasTerminal) {
            logError("Stored refresh token was rejected; sign-in required");
            return self->setState(AuthState::Idle);
        }
        logInfo("Startup refresh failed (transient); keeping the session and retrying");
        self->setState(AuthState::Authenticated);
        self->scheduleRetry();
    });
}

// Makes `session` the current one: stores it first, and only then switches the
// client's. Replacing the session also invalidates any refresh of the previous
// one still in flight (its result is dropped) and tells that refresh's waiters
// it succeeded, since a valid token is now in place. False, changing nothing,
// when storing fails.
bool AuthFlow::install(const Session &session) {
    const auto previous = this->session();
    if (!store_.save(session)) return false;

    if (previous && !isEmpty(previous->userId) && !isEmpty(session.userId) && previous->userId != session.userId) {
        // A stored email stays when the answer has none; the previous account's
        // must not be shown for this one.
        if (isEmpty(session.email)) store_.eraseEmail();
        if (isEmpty(session.username)) store_.eraseUsername();
        logInfo("TIDAL sign-in: a different account than before. Pulled playlists and their "
                "sync records are kept; Pull's preview lists any removals before it changes anything");
    }

    const Waiters waiters = abandonRefresh();
    api_.setSession(session);
    {
        const std::lock_guard lock(mutex_);
        lastRefresh_ = {};
    }
    // Stream URLs resolved with the previous session may carry its quality cap;
    // resolve again with this one.
    streams_->clear();
    scheduleRefresh();

    const bool wasAuthenticated = state() == AuthState::Authenticated;
    setState(AuthState::Authenticated);
    // The account and the sign-in type shown may have changed.
    if (wasAuthenticated) postChanged();

    info("TIDAL session: " + std::string(clientLogName(session.clientKind)) + " (new sign-in)");
    for (const auto &waiter : waiters) waiter(true);
    return true;
}

void AuthFlow::signOut() {
    stopTimers();
    refreshTimer_.reset();
    store_.clear();

    // Its waiters are told after the session is gone, so they see the
    // signed-out state.
    const Waiters waiters = abandonRefresh();
    api_.setSession(std::nullopt);
    setDeviceSignIn(std::nullopt);
    done_ = nullptr;
    clearBrowser();
    browserMessage_.reset();
    errorMessage_.reset();
    setState(AuthState::Idle);

    for (const auto &waiter : waiters) waiter(false);
    logInfo("Signed out");
}

// MARK: - Device code

void AuthFlow::start(Finished done) {
    cancel();
    // One sign-in at a time: a pending browser sign-in is abandoned.
    if (isBrowserPending()) {
        clearBrowser();
        browserMessage_.reset();
        postChanged();
    }

    done_ = std::move(done);
    errorMessage_.reset();
    setState(AuthState::RequestingDeviceCode);
    logInfo("Starting device code authentication...");

    api_.requestDeviceCode([self = shared_from_this()](const DeviceCode *code, const std::optional<Failure> &failure) {
        if (code) self->showCode(*code);
        else self->fail(failure.value_or(Failure{}));
    });
}

// On the thread that brought the answer.
void AuthFlow::showCode(const DeviceCode &code) {
    // The completed address carries the user's code, so the browser lands on an
    // already-filled page instead of asking them to type it.
    const std::string url = code.verificationUrlComplete.value_or(code.verificationUrl);
    setDeviceSignIn(DeviceSignIn{code.deviceCode, code.userCode, url});
    setState(AuthState::WaitingForApproval);

    const auto parts = url::splitLikeNSURL(url);
    logDebug("Opening " + (parts && parts->hasHost ? parts->host : std::string("link.tidal.com")) + " for device authorization");
    (void)host_.openUrl(url);

    const auto keep = [](AuthFlow &self, TimerToken &timer) {
        if (timer) self.forgottenTimers_.push_back(std::move(timer));
    };
    executor_->postMain([self = shared_from_this(), interval = std::max(code.interval, kDeviceCodePollInterval), keep] {
        keep(*self, self->pollTimer_);
        self->pollTimer_ = self->executor_->every(millis(interval), Millis(0), [weak = self->weak_from_this()] {
            if (const auto flow = weak.lock()) flow->poll();
        }, WhileTracking::Wait);
    });
    executor_->postMain([self = shared_from_this(), limit = code.expiresIn, keep] {
        keep(*self, self->timeoutTimer_);
        self->timeoutTimer_ = self->executor_->after(millis(limit), [weak = self->weak_from_this()] {
            if (const auto flow = weak.lock()) flow->timeOut();
        }, WhileTracking::Wait);
    });
}

void AuthFlow::poll() {
    const auto signIn = deviceSignIn();
    if (!signIn) return stopTimers();
    if (isPolling_.exchange(true)) return logDebug("Poll still in flight, skipping this tick");

    api_.pollForToken(signIn->deviceCode, [self = shared_from_this(), code = signIn->deviceCode](const Session *session,
                                                                                               const std::optional<Failure> &failure) {
        self->isPolling_ = false;
        // An answer to a code nobody waits for any more, or after the flow has
        // finished: it must not end a signed-in state.
        const auto current = self->deviceSignIn();
        if (code != (current ? current->deviceCode : "") || self->state() == AuthState::Authenticated) {
            return logDebug("Discarding stale device-code poll result");
        }
        if (session) return self->succeed(*session);
        const Failure why = failure.value_or(Failure{});
        if (why.code == ErrorCode::DeviceCodePending) return logDebug("Waiting for user authorization...");
        if (why.code == ErrorCode::DeviceCodeExpired || why.code == ErrorCode::AuthorizationDenied) return self->fail(why);
        logDebug("Poll error: " + why.message);  // keep trying
    });
}

void AuthFlow::stopTimers() {
    pollTimer_.reset();
    timeoutTimer_.reset();
}

// A cancel on the main thread must not land in the middle of these two, which
// the network's threads call.
void AuthFlow::succeed(Session session) {
    if (!executor_->onMain()) {
        return executor_->postMain([self = shared_from_this(), session = std::move(session)] { self->succeed(session); });
    }
    stopTimers();
    if (!install(session)) {
        return fail({ErrorCode::KeychainStore, "Signed in, but the sign-in could not be saved to " + host_.secretPlace + ". Try again."});
    }
    setDeviceSignIn(std::nullopt);
    logInfo("Authentication successful");
    finish(std::nullopt);
}

void AuthFlow::fail(Failure failure) {
    if (!executor_->onMain()) {
        return executor_->postMain([self = shared_from_this(), failure = std::move(failure)] { self->fail(failure); });
    }
    stopTimers();
    errorMessage_ = failure.message;
    setState(AuthState::Error);
    setDeviceSignIn(std::nullopt);
    error("Authentication failed: " + failure.message);
    finish(std::move(failure));
}

void AuthFlow::timeOut() {
    stopTimers();
    errorMessage_ = "Authentication timed out. Please try again.";
    setState(AuthState::Error);
    setDeviceSignIn(std::nullopt);
    logError("Authentication timed out");
    finish(Failure{ErrorCode::DeviceCodeExpired, *errorMessage_});
}

void AuthFlow::finish(std::optional<Failure> failure) {
    if (auto done = std::exchange(done_, nullptr)) {
        executor_->postMain([done = std::move(done), failure = std::move(failure)] { done(failure); });
    }
}

void AuthFlow::cancel() {
    stopTimers();
    setDeviceSignIn(std::nullopt);
    done_ = nullptr;
    if (state() != AuthState::Authenticated) setState(AuthState::Cancelled);
}

// MARK: - Browser

void AuthFlow::clearBrowser() {
    pkce_ = nullptr;
    isExchanging_ = false;
}

bool AuthFlow::beginBrowser() {
    // One sign-in at a time: a device-code flow in progress is abandoned.
    const AuthState current = state();
    if (current == AuthState::RequestingDeviceCode || current == AuthState::WaitingForApproval || current == AuthState::ExchangingToken) {
        stopTimers();
        setDeviceSignIn(std::nullopt);
        done_ = nullptr;
        setState(AuthState::Idle);
    }

    const auto pkce = newPkceState(clock_->wall());
    if (!pkce) {
        clearBrowser();
        browserMessage_ = "Could not start the sign-in: the system random generator failed.";
        logError("Browser sign-in: could not create the PKCE verifier");
        postChanged();
        return false;
    }
    pkce_ = std::make_shared<const PkceState>(*pkce);
    isExchanging_ = false;
    browserMessage_.reset();

    const bool isOpened = host_.openUrl(authorizeUrl(*pkce));
    if (isOpened) {
        logInfo("Browser sign-in: opened login.tidal.com in the default browser");
    } else {
        clearBrowser();
        browserMessage_ = "Could not open the default browser.";
        logError("Browser sign-in: could not open the default browser");
    }
    postChanged();
    return isOpened;
}

void AuthFlow::cancelBrowser() {
    if (!isBrowserPending() && !browserMessage_) return;
    clearBrowser();
    browserMessage_.reset();
    logInfo("Browser sign-in: cancelled");
    postChanged();
}

void AuthFlow::finishBrowserStep(OptionalText message, const BrowserFinished &done) {
    browserMessage_ = message;
    postChanged();
    if (done) done(!message, message);
}

void AuthFlow::finishBrowser(std::string pasted, BrowserFinished done) {
    if (!executor_->onMain()) {
        return executor_->postMain([self = shared_from_this(), pasted = std::move(pasted), done = std::move(done)] {
            self->finishBrowser(pasted, done);
        });
    }
    if (isExchanging_) {
        if (done) done(false, "The sign-in is already being finished.");
        return;
    }

    const auto pkce = pkce_;
    const PastedCode code = parsePastedCode(pasted, pkce.get(), clock_->wall());
    if (code.status != PastedCodeStatus::Ok) {
        if (code.status == PastedCodeStatus::Expired) clearBrowser();
        info("Browser sign-in: pasted text not accepted (reason " + std::to_string(static_cast<int>(code.status)) + ")");
        return finishBrowserStep(std::string(pastedCodeMessage(code.status)), done);
    }

    isExchanging_ = true;
    browserMessage_.reset();
    postChanged();
    api_.exchangeCode(code.code, *pkce, [self = shared_from_this(), pkce, done = std::move(done)](const Session *session,
                                                                                               const std::optional<Failure> &failure) {
        const auto result = session ? std::optional(*session) : std::nullopt;
        self->onMain([self, pkce, result, failure, done] { self->endExchange(pkce, result, failure, done); });
    });
}

void AuthFlow::endExchange(const std::shared_ptr<const PkceState> &pkce, const std::optional<Session> &session,
                           const std::optional<Failure> &failure, const BrowserFinished &done) {
    if (pkce_ != pkce) return logInfo("Browser sign-in: result dropped (the sign-in was cancelled or restarted)");
    isExchanging_ = false;

    if (session) {
        const bool hadSession = this->session() != nullptr;
        clearBrowser();
        if (!install(*session)) {
            return finishBrowserStep("Signed in, but the sign-in could not be saved to " + host_.secretPlace +
                                         (hadSession ? ". The previous sign-in stays active." : ". Try again."),
                                     done);
        }
        logInfo("Browser sign-in: finished");
        return finishBrowserStep(std::nullopt, done);
    }

    const Failure why = failure.value_or(Failure{.message = "unknown error"});
    if (why.code && isRetryable(*why.code)) {
        // The code was not spent: keep the attempt for another click.
        return finishBrowserStep("Could not reach TIDAL (" + why.message + "). Check the connection and click Finish sign-in again.", done);
    }
    clearBrowser();
    finishBrowserStep("TIDAL did not accept the sign-in (" + why.message +
                          "). Each address works once and only for a few minutes: start again with the browser sign-in button.",
                      done);
}

// MARK: - Refresh

void AuthFlow::refresh(bool force, std::function<void(bool)> done) {
    const auto session = this->session();
    if (!session) {
        logInfo("refreshToken: no refresh token available");
        if (done) done(false);
        return;
    }
    if (!force && !session->needsRefresh(clock_->wall())) {
        if (done) done(true);
        return;
    }

    std::uint64_t generation = 0;
    {
        const std::lock_guard lock(mutex_);
        if (done) waiters_.push_back(std::move(done));
        if (isRefreshing_) return logInfo("refreshToken: refresh already in flight, waiting for its result");
        isRefreshing_ = true;
        generation = generation_;
    }
    logInfo("refreshToken: starting refresh");
    api_.refreshToken([self = shared_from_this(), generation](const Session *renewed, const std::optional<Failure> &failure) {
        self->finishRefresh(renewed, failure, generation);
    });
}

AuthFlow::Waiters AuthFlow::abandonRefresh() {
    const std::lock_guard lock(mutex_);
    ++generation_;
    isRefreshing_ = false;
    return std::exchange(waiters_, {});
}

void AuthFlow::finishRefresh(const Session *session, const std::optional<Failure> &failure, std::uint64_t generation) {
    Waiters waiters;
    {
        const std::lock_guard lock(mutex_);
        // The waiters were told by whoever raised the generation.
        if (generation != generation_) {
            return logInfo("refreshToken: result discarded (signed out or signed in again during refresh)");
        }
        isRefreshing_ = false;
        waiters = std::exchange(waiters_, {});
        lastRefresh_.attempted = clock_->wall();
    }

    if (session) {
        api_.setSession(*session);
        (void)store_.save(*session);
        scheduleRefresh();
        {
            const std::lock_guard lock(mutex_);
            lastRefresh_.error.reset();
            lastRefresh_.wasTerminal = false;
        }
        info("refreshToken: success, new expiry in " + num::fixed(unixSeconds(session->expiry) - unixSeconds(clock_->wall()), 0) + "s");
    } else {
        const Failure why = failure.value_or(Failure{.message = "unknown error"});
        {
            const std::lock_guard lock(mutex_);
            lastRefresh_.error = why.message;
            lastRefresh_.wasTerminal = why.code && isTerminalAuthFailure(*why.code);
        }
        // Not signed out here: that would wipe the refresh token before the
        // caller can decide or the user can try again.
        error("refreshToken: failed - " + why.message);
    }
    for (const auto &waiter : waiters) waiter(session != nullptr);
}

void AuthFlow::ensureValidToken(Finished done) {
    // Asks for the session, not the state: a refresh that failed at the start for
    // transient reasons leaves a perfectly usable refresh token behind.
    const auto session = this->session();
    if (!session || session->refreshToken.empty()) {
        error("ensureValidToken: no usable session (state=" + std::to_string(static_cast<int>(state())) + ", session=" + (session ? "yes" : "no") +
              ") \xE2\x80\x94 playback will fail");
        return done(Failure{ErrorCode::NotAuthenticated, "Not authenticated"});
    }

    const WallTime now = clock_->wall();
    const bool isValid = session->isValid(now), needsRefresh = session->needsRefresh(now);
    if (isValid && !needsRefresh) return done(std::nullopt);

    info("ensureValidToken: token expired/expiring (valid=" + std::to_string(isValid) + ", needsRefresh=" + std::to_string(needsRefresh) +
         "), refreshing on-demand");
    refresh(false, [done = std::move(done)](bool succeeded) {
        if (succeeded) return done(std::nullopt);
        logError("ensureValidToken: on-demand refresh failed \xE2\x80\x94 playback will fail until reconnect");
        done(Failure{ErrorCode::TokenRefreshFailed, "Failed to refresh token"});
    });
}

// MARK: - The timer that renews

void AuthFlow::scheduleRefresh() {
    onMain([self = shared_from_this()] { self->refreshTimer_.reset(); });
    const auto session = this->session();
    if (!session || session->refreshToken.empty()) return;
    const double left = unixSeconds(session->expiry) - unixSeconds(clock_->wall());
    armRefresh(std::max(left - kTokenRefreshBuffer, kLeastRefreshDelay), false);
}

void AuthFlow::scheduleRetry() {
    if (lastRefresh().wasTerminal) return logInfo("refreshToken: grant rejected, not retrying");
    armRefresh(kRefreshRetryDelay, true);
}

// The only one that sets refreshTimer_, so that there is never a second.
void AuthFlow::armRefresh(double seconds, bool isRetry) {
    executor_->postMain([self = shared_from_this(), seconds, isRetry] {
        self->refreshTimer_ = self->executor_->after(millis(seconds), [weak = self->weak_from_this(), isRetry] {
            const auto flow = weak.lock();
            if (!flow) return;
            logDebug(isRetry ? "Token refresh retry triggered" : "Proactive token refresh triggered");
            flow->refresh(true, [weak](bool succeeded) {
                if (succeeded) return logInfo("Token refresh succeeded");
                logError("Token refresh failed");
                if (const auto still = weak.lock()) still->scheduleRetry();
            });
        }, WhileTracking::Wait);
        logDebug("Token refresh scheduled in " + num::fixed(seconds, 0) + " seconds");
    });
}

JL_COMPONENT_END
