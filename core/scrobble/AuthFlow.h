//
//  AuthFlow.h
//  foo_jl_scrobble_mac
//
//  Signing in to Last.fm through the browser, and the account that is kept. Main thread.
//

#pragma once

#include "common/Observers.h"
#include "common/Settings.h"
#include "scrobble/LastFmApi.h"

JL_COMPONENT_BEGIN(scrobble)

enum class AuthState {
    NotAuthenticated,
    RequestingToken,
    WaitingForApproval,                             // the browser is open; Last.fm is asked again and again
    ExchangingToken,                                // being asked right now
    Authenticated,
    Error
};

class AuthFlow {
public:
    struct Host {
        std::function<void(const std::string& url)> openUrl;
        /// Whether the platform can show this picture
        std::function<bool(const Bytes& data)> isPicture;
    };
    AuthFlow(LastFmApi& api, std::shared_ptr<HttpClient> http, std::shared_ptr<Executor> executor, std::shared_ptr<SecretStore> secrets, Host host);

    /// When the state has changed, before the call that did it returns, and when the picture has come
    ObserverList<> changed;

    AuthState state() const { return state_; }
    bool isAuthenticated() const { return state_ == AuthState::Authenticated && session_ && session_->isValid(); }
    const std::optional<Session>& session() const { return session_; }
    const std::optional<std::string>& errorMessage() const { return errorMessage_; }
    const std::string& pictureUrl() const { return pictureUrl_; }
    const SharedBytes& picture() const { return picture_; }

    /// The account of the last run
    void loadStoredSession();
    /// `done` isn't called if this is cancelled or started again
    using Done = std::function<void(const std::optional<ApiError>& error)>;
    void start(Done done);
    void cancel();
    void signOut();
    /// Signs out if Last.fm refuses the session. `done` gets false then, and without an account.
    void validate(std::function<void(bool valid)> done);

private:
    void setState(AuthState state);
    void poll();
    void succeed(Session session);
    void fail(const ApiError& error);
    void stopTimers();
    void fetchPicture();
    void clearStoredSession();
    /// Replies still on their way will be ignored
    void abandonAttempt();

    LastFmApi& api_;
    std::shared_ptr<HttpClient> http_;
    std::shared_ptr<Executor> executor_;
    std::shared_ptr<SecretStore> secrets_;
    Host host_;
    const std::string sessionSecret_, usernameSecret_;

    AuthState state_ = AuthState::NotAuthenticated;
    std::optional<Session> session_;
    std::optional<std::string> errorMessage_;
    std::string pictureUrl_;
    SharedBytes picture_;

    std::optional<std::string> token_;                             // waits for approval
    bool exchanging_ = false;
    std::uint64_t attempt_ = 0;                                    // tells apart sign-ins started one after another
    Done done_;
    TimerToken pollTimer_;
    TimerToken timeoutTimer_;
    LifeToken life_;
};

JL_COMPONENT_END
