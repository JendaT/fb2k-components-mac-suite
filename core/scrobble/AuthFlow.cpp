//
//  AuthFlow.cpp
//  foo_jl_scrobble_mac
//

#include "scrobble/AuthFlow.h"

#include "common/Text.h"
#include "common/Url.h"
#include "scrobble/ScrobblePolicy.h"

JL_COMPONENT_BEGIN(scrobble)

// Libre.fm blocks clients that ask more often than every few seconds
static constexpr double kGnuFmPollInterval = 10;

AuthFlow::AuthFlow(LastFmApi& api, std::shared_ptr<HttpClient> http, std::shared_ptr<Executor> executor, std::shared_ptr<SecretStore> secrets, Host host)
    : api_(api), http_(std::move(http)), executor_(std::move(executor)), secrets_(std::move(secrets)), host_(std::move(host)),
      sessionSecret_(api.endpoint().secretPrefix + "_session"), usernameSecret_(api.endpoint().secretPrefix + "_username") {}

void AuthFlow::setState(AuthState state) {
    if (state_ == state) return;
    state_ = state;
    changed.notify();
}

void AuthFlow::loadStoredSession() {
    const Result<std::string> key = secrets_->load(sessionSecret_);
    const Result<std::string> username = secrets_->load(usernameSecret_);
    if (!key || !username || key.value().empty() || username.value().empty()) return;

    session_ = Session{key.value(), username.value(), false};
    api_.setSession(session_);
    setState(AuthState::Authenticated);
    fetchPicture();
}

void AuthFlow::start(Done done) {
    cancel();
    done_ = std::move(done);
    errorMessage_.reset();
    setState(AuthState::RequestingToken);

    api_.requestToken(life_.guard([this, attempt = attempt_](const ApiReply<std::string>& reply) {
        if (attempt != attempt_) return;     // cancelled or started again
        if (reply.error) {
            fail(*reply.error);
            return;
        }
        token_ = reply.value;
        setState(AuthState::WaitingForApproval);
        host_.openUrl(api_.authorizationUrl(*token_));

        const auto seconds = [](double s) { return Millis(static_cast<std::int64_t>(s * 1000)); };
        pollTimer_ = executor_->every(seconds(api_.endpoint().isLastFm() ? LastFm::kAuthPollInterval : kGnuFmPollInterval), Millis(0), [this] { poll(); }, WhileTracking::Wait);
        timeoutTimer_ = executor_->after(seconds(LastFm::kAuthTimeout), [this] {
            fail(lastFmError(LastFmErrorOperationFailed, "Authentication timed out. Please try again."));
        }, WhileTracking::Wait);
    }));
}

void AuthFlow::poll() {
    if (!token_) {
        stopTimers();
        return;
    }
    if (exchanging_) return;
    exchanging_ = true;
    setState(AuthState::ExchangingToken);

    api_.requestSession(*token_, life_.guard([this, attempt = attempt_](const ApiReply<Session>& reply) {
        if (attempt != attempt_) return;
        exchanging_ = false;
        if (!token_) return;                 // timed out meanwhile
        if (!reply.error) succeed(reply.value);
        // Not approved yet, or a passing problem: the timeout ends it
        else if (reply.error->code == LastFmErrorNotAuthorized || ScrobbleActionForError(*reply.error) == ScrobbleErrorActionRetry) setState(AuthState::WaitingForApproval);
        else fail(*reply.error);
    }));
}

void AuthFlow::succeed(Session session) {
    stopTimers();
    if (!secrets_->save(sessionSecret_, session.key) || !secrets_->save(usernameSecret_, session.username)) {
        clearStoredSession();
        fail(lastFmError(LastFmErrorOperationFailed, "The sign-in could not be saved in the Keychain."));
        return;
    }
    session_ = std::move(session);
    api_.setSession(session_);
    setState(AuthState::Authenticated);
    token_.reset();
    fetchPicture();
    if (const Done done = std::exchange(done_, nullptr)) done(std::nullopt);
}

void AuthFlow::fail(const ApiError& error) {
    stopTimers();
    errorMessage_ = error.message;
    setState(AuthState::Error);
    token_.reset();
    if (const Done done = std::exchange(done_, nullptr)) done(error);
}

void AuthFlow::stopTimers() {
    pollTimer_.reset();
    timeoutTimer_.reset();
}

void AuthFlow::clearStoredSession() {
    (void)secrets_->erase(sessionSecret_);
    (void)secrets_->erase(usernameSecret_);
}

void AuthFlow::abandonAttempt() {
    stopTimers();
    ++attempt_;
    exchanging_ = false;
}

void AuthFlow::cancel() {
    abandonAttempt();
    token_.reset();
    done_ = nullptr;
    if (state_ != AuthState::Authenticated) setState(AuthState::NotAuthenticated);
}

void AuthFlow::signOut() {
    abandonAttempt();
    clearStoredSession();
    session_.reset();
    api_.setSession(std::nullopt);
    token_.reset();
    done_ = nullptr;
    errorMessage_.reset();
    pictureUrl_.clear();
    picture_.reset();
    setState(AuthState::NotAuthenticated);
}

void AuthFlow::validate(std::function<void(bool valid)> done) {
    if (!isAuthenticated()) {
        done(false);
        return;
    }
    api_.validateSession(life_.guard([this, done = std::move(done)](const ApiReply<LastFmApi::Validation>& reply) {
        if (!reply.value.valid && reply.error && requiresReauth(*reply.error)) signOut();
        done(reply.value.valid);
    }));
}

void AuthFlow::fetchPicture() {
    if (!api_.endpoint().isLastFm()) return;     // only Last.fm's is shown
    api_.fetchUserInfo(life_.guard([this](const ApiReply<LastFmApi::UserInfo>& reply) {
        const std::string& address = reply.value.imageUrl;
        const std::optional<url::Parts> parts = url::splitLikeNSURL(address);
        if (address.empty() || !parts) return;
        pictureUrl_ = address;
        const std::string scheme = text::lowerAscii(parts->scheme);
        if (scheme != "https" && scheme != "http") return;

        HttpRequest request;
        request.url = address;
        http_->send(std::move(request), {}, [executor = executor_, deliver = life_.guard([this](const SharedBytes& data) {
            if (!host_.isPicture(*data)) return;
            picture_ = data;
            changed.notify();
        })](Result<HttpResponse> result) mutable {
            if (!result) return;
            executor->postMain([deliver = std::move(deliver), data = std::make_shared<const Bytes>(std::move(result.value().body))]() mutable { deliver(data); });
        });
    }));
}

JL_COMPONENT_END
