//
//  AuthFlow.h
//
//  Sign-in: the OAuth Device Code flow (state machine below) and the browser
//  sign-in (Authorization Code + PKCE, a separate pending flag so a signed-in
//  session stays Authenticated while the user switches). Owns the session: it
//  alone sets that of the API client, stores it and renews it.
//

#pragma once

#include "common/Observers.h"
#include "tidal/ApiClient.h"
#include "tidal/SessionStore.h"
#include "tidal/StreamCache.h"

JL_COMPONENT_BEGIN(tidal)

/// The numbers are in the log.
enum class AuthState : int {
    Idle,                  // not signed in, nothing on the way
    RequestingDeviceCode,
    WaitingForApproval,    // the code is shown to the user, TIDAL is asked again and again
    ExchangingToken,       // never set
    Authenticated,
    Cancelled,
    Error
};

/// What the platform does for it.
struct AuthHost {
    /// Opens an address in the default browser; false when it can't. Called on
    /// any thread.
    std::function<bool(const std::string &url)> openUrl;
    /// The country of the system's settings, "CZ".
    std::function<OptionalText()> systemCountry;
    /// Where the tokens are kept, as messages call it: "the Keychain".
    std::string secretPlace;
};

/// The last token refresh of this run.
struct RefreshOutcome {
    std::optional<WallTime> attempted;  // missing: none, or a new sign-in since
    OptionalText error;                 // missing after a success too
    /// The grant itself was rejected, as opposed to a transient network or
    /// server failure. Only this justifies discarding the stored session.
    bool wasTerminal = false;
};

/// Main thread, except where it says any. Only as a shared_ptr.
///
/// Every request on the way holds the flow, so it outlives its owner until the
/// transport has answered and the main thread has done what that posted; it may
/// end on the transport's thread. The executor, the stores and what AuthHost's
/// functions capture have to work until then. A renewal answered meanwhile is
/// still stored, or its refresh token would be lost.
///
/// When the program quits: the client's close(), which makes every answer still
/// to come a failure, then drop the tokens of `changed` and let go of the flow.
class AuthFlow : public std::enable_shared_from_this<AuthFlow> {
public:
    using Finished = ApiClient::Finished;
    /// `message` is a plain-language reason when it didn't succeed.
    using BrowserFinished = std::function<void(bool succeeded, const OptionalText &message)>;

    /// Also takes over the client's token refresh. `streams` is cleared by a new
    /// sign-in.
    static std::shared_ptr<AuthFlow> make(ApiClient api, std::shared_ptr<Executor> executor, std::shared_ptr<Clock> clock,
                                          std::shared_ptr<SecretStore> secrets, std::shared_ptr<DetailStore> details,
                                          std::shared_ptr<StreamCache> streams, AuthHost host);

    /// After the state or the browser sign-in has changed, never inside the call
    /// that did it.
    ObserverList<> changed;

    // MARK: Any thread

    AuthState state() const { return state_; }
    std::shared_ptr<const Session> session() const { return api_.session(); }
    /// Signed in, and the access token is still valid. Use hasSession() for what
    /// the UI offers instead: an expiring token refreshes on demand, so this can
    /// be false while everything works.
    bool isAuthenticated() const;
    /// A usable session exists at all, however fresh its access token is.
    bool hasSession() const;
    RefreshOutcome lastRefresh() const;
    /// To show while the state is WaitingForApproval.
    OptionalText userCode() const;
    OptionalText verificationUrl() const;

    /// Asks for new tokens, unless they are fresh. `force`: although the stored
    /// one has not locally expired. The 401 path needs this: the server has
    /// already rejected the token, so a local clock check would wave it through
    /// and the retry would re-send it. One request at a time, whose result all
    /// who ask meanwhile get. `done` runs on any thread and never needs the main
    /// thread to be free.
    void refresh(bool force, std::function<void(bool succeeded)> done);

    /// As above, for a request that needs a token.
    void ensureValidToken(Finished done);

    // MARK: State

    /// Of the state Error.
    const OptionalText &errorMessage() const { return errorMessage_; }

    /// From beginBrowser() until the exchange succeeds, the code is rejected, the
    /// attempt expires, or it is cancelled. Independent of state(): a signed-in
    /// session stays Authenticated meanwhile.
    bool isBrowserPending() const { return pkce_ != nullptr; }
    /// A pasted code is being exchanged for tokens.
    bool isExchanging() const { return isExchanging_; }
    /// Why the last step failed; missing after a success or a new start.
    const OptionalText &browserMessage() const { return browserMessage_; }

    // MARK: What the user does

    /// Once, at the start of the program.
    void loadStoredSession();

    /// The device code flow: opens the browser for the user to approve and asks
    /// TIDAL until they have. `done` is dropped by cancel(), beginBrowser(),
    /// signOut() and the next start(). It can report the failure of an attempt
    /// that this one overtook, and then isn't called for this one's own end: what
    /// is shown has to follow `changed` and state().
    void start(Finished done);
    void cancel();

    /// Starts the browser sign-in: a new PKCE verifier (memory only) and TIDAL's
    /// login page in the default browser. Abandons a device-code flow in
    /// progress. False when the browser could not be opened.
    bool beginBrowser();

    /// Finishes it with the address the user copied from the page TIDAL landed
    /// on. On success the new session replaces the current one (stored first; the
    /// old one stays if storing fails). A transient failure keeps the attempt so
    /// the same address can be tried again; a rejected code ends it. Results for
    /// a cancelled or restarted attempt are dropped without calling `done`. Any
    /// thread; `done` runs on the main one.
    void finishBrowser(std::string pasted, BrowserFinished done);

    /// Leaves state() and the session alone.
    void cancelBrowser();

    /// Also clears what is stored.
    void signOut();

private:
    struct DeviceSignIn {
        std::string deviceCode, userCode, url;
    };
    using Waiters = std::vector<std::function<void(bool)>>;

    AuthFlow(ApiClient api, std::shared_ptr<Executor> executor, std::shared_ptr<Clock> clock, SessionStore store,
             std::shared_ptr<StreamCache> streams, AuthHost host);

    void setState(AuthState state);
    void postChanged();
    void onMain(Task task);

    void showCode(const DeviceCode &code);
    void poll();
    void stopTimers();
    void succeed(Session session);
    void fail(Failure failure);
    void timeOut();
    void finish(std::optional<Failure> failure);
    void setDeviceSignIn(std::optional<DeviceSignIn> signIn);
    std::optional<DeviceSignIn> deviceSignIn() const;

    void clearBrowser();
    void endExchange(const std::shared_ptr<const PkceState> &pkce, const std::optional<Session> &session,
                     const std::optional<Failure> &failure, const BrowserFinished &done);
    void finishBrowserStep(OptionalText message, const BrowserFinished &done);

    bool install(const Session &session);
    Waiters abandonRefresh();
    void finishRefresh(const Session *session, const std::optional<Failure> &failure, std::uint64_t generation);
    void scheduleRefresh();
    void scheduleRetry();
    void armRefresh(double seconds, bool isRetry);

    const ApiClient api_;
    const std::shared_ptr<Executor> executor_;
    const std::shared_ptr<Clock> clock_;
    const SessionStore store_;
    const std::shared_ptr<StreamCache> streams_;
    const AuthHost host_;

    std::atomic<AuthState> state_ = AuthState::Idle;
    /// One poll in flight at a time: a slow answer must not overlap the next
    /// request.
    std::atomic<bool> isPolling_ = false;

    mutable std::mutex mutex_;  // guards the five below
    std::optional<DeviceSignIn> deviceSignIn_;
    RefreshOutcome lastRefresh_;
    bool isRefreshing_ = false;
    Waiters waiters_;
    // Raised by signOut() and by a new session to invalidate a refresh in
    // flight, so its result can neither resurrect a session after sign-out nor
    // overwrite a newer sign-in with the old session's tokens.
    std::uint64_t generation_ = 0;

    // Main thread only.
    OptionalText errorMessage_;
    Finished done_;
    /// Of the pending browser sign-in. Its identity tells a current exchange
    /// result from a stale one.
    std::shared_ptr<const PkceState> pkce_;
    bool isExchanging_ = false;
    OptionalText browserMessage_;
    TimerToken pollTimer_, timeoutTimer_, refreshTimer_;
    // Those of a sign-in that another one overtook. They go on, and nothing
    // stops them.
    std::vector<TimerToken> forgottenTimers_;
};

JL_COMPONENT_END
