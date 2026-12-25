//
//  AuthFlow.cpp
//  foo_jl_scrobble_mac
//

#include "scrobble/AuthFlow.h"

#include "common/Text.h"
#include "common/Url.h"
#include "scrobble/LastFmConstants.h"

JL_COMPONENT_BEGIN(scrobble)

static constexpr const char* kSessionAccount = "lastfm_session";
static constexpr const char* kUsernameAccount = "lastfm_username";

AuthFlow::AuthFlow(LastFmApi& api, std::shared_ptr<HttpClient> http, std::shared_ptr<Executor> executor, std::shared_ptr<SecretStore> secrets, Host host)
    : api_(api), http_(std::move(http)), executor_(std::move(executor)), secrets_(std::move(secrets)), host_(std::move(host)) {}

void AuthFlow::setState(AuthState state) {
    if (state_ == state) return;
    state_ = state;
    changed.notify();
}

void AuthFlow::loadStoredSession() {
    const Result<std::string> key = secrets_->load(kSessionAccount);
    const Result<std::string> username = secrets_->load(kUsernameAccount);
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

    api_.requestToken(life_.guard([this](const ApiReply<std::string>& reply) {
        if (reply.error) {
            fail(*reply.error);
            return;
        }
        token_ = reply.value;
        setState(AuthState::WaitingForApproval);
        host_.openUrl(api_.authorizationUrl(*token_));

        if (pollTimer_) forgottenTimers_.push_back(std::move(pollTimer_));
        if (timeoutTimer_) forgottenTimers_.push_back(std::move(timeoutTimer_));
        const auto seconds = [](double s) { return Millis(static_cast<std::int64_t>(s * 1000)); };
        pollTimer_ = executor_->every(seconds(LastFm::kAuthPollInterval), Millis(0), [this] { poll(); }, WhileTracking::Wait);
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

    api_.requestSession(*token_, life_.guard([this](const ApiReply<Session>& reply) {
        exchanging_ = false;
        if (!token_) return;                 // cancelled or timed out meanwhile
        if (!reply.error) succeed(reply.value);
        else if (reply.error->source == ApiError::Source::LastFm && reply.error->code == LastFmErrorNotAuthorized) setState(AuthState::WaitingForApproval);
        else fail(*reply.error);
    }));
}

void AuthFlow::succeed(Session session) {
    stopTimers();
    session_ = std::move(session);
    api_.setSession(session_);
    // What couldn't be stored is asked for again after the next start
    (void)secrets_->save(kSessionAccount, session_->key);
    (void)secrets_->save(kUsernameAccount, session_->username);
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

void AuthFlow::cancel() {
    stopTimers();
    token_.reset();
    done_ = nullptr;
    if (state_ != AuthState::Authenticated) setState(AuthState::NotAuthenticated);
}

void AuthFlow::signOut() {
    stopTimers();
    (void)secrets_->erase(kSessionAccount);
    (void)secrets_->erase(kUsernameAccount);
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
