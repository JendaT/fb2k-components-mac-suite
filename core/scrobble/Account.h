//
//  Account.h
//  foo_jl_scrobble_mac
//
//  One scrobbling service as the user sees it: connection, credentials,
//  on/off, and the queue behind it. Main thread only, except where noted.
//

#pragma once

#include "common/Input.h"
#include "common/Log.h"
#include "scrobble/AuthFlow.h"
#include "scrobble/LastFmBackend.h"
#include "scrobble/ScrobbleSettings.h"
#include "scrobble/ServiceInfo.h"
#include "scrobble/Submitter.h"
#include "scrobble/TokenBackends.h"

JL_COMPONENT_BEGIN(scrobble)

class Account {
public:
    /// What all accounts share
    struct Shared {
        ScrobbleSettings& settings;
        ServiceHttp& serviceHttp;
        std::shared_ptr<HttpClient> http;           // for the Last.fm protocol
        std::shared_ptr<SecretStore> secrets;
        std::shared_ptr<Clock> clock;
        std::shared_ptr<Executor> executor;
        std::shared_ptr<Prompts> prompts;
        std::shared_ptr<Log> log;
        AuthFlow::Host host;
        ClientInfo client;
        /// Last.fm's own, which the widget uses too
        LastFmApi& lastFm;
        AuthFlow& lastFmAuth;
    };

private:
    // First, since the submitter is made with them
    const ServiceInfo& info_;
    const Shared shared_;
    std::unique_ptr<TokenBackend> tokenBackend_;    // null for browser services
    std::unique_ptr<LastFmBackend> browserBackend_; // null for the others

public:
    Account(const ServiceInfo& info, const Shared& shared, std::shared_ptr<QueueFile> queueFile);
    Account(const Account&) = delete;
    Account& operator=(const Account&) = delete;

    const ServiceInfo& info() const { return info_; }

    /// Its status or connection, before the call that did it returns, or how its last batch ended. Changes of the queue
    /// alone are told by the queue.
    ObserverList<> changed;
    ObserverList<const LastFmReply::ScrobbleCounts&> scrobbled;

    QueueStore queue;
    Submitter submitter;

    /// Browser sign-in; null for the other kinds and before a server is known
    const AuthFlow* auth() const { return auth_; }
    const std::string& username() const { return username_; }   // empty: not known
    const std::string& server() const { return server_; }

    bool isConnected() const { return connection_ == Connection::Active; }
    bool needsSignIn() const { return connection_ == Connection::NeedsSignIn; }
    bool isSigningIn() const;
    /// Off: plays are neither queued nor sent; the connection stays
    bool isEnabled() const { return enabled_; }
    void setEnabled(bool enabled);
    /// Scrobbles waiting or being sent
    std::size_t queuedCount() const { return queue.pendingCount() + queue.inFlightCount(); }
    /// One line for the preferences list
    std::string statusText() const;

    /// Loads the saved connection and queue, and starts submitting
    void start();

    /// Browser services: opens the browser; follow isSigningIn() and statusText(). `server` as typed. `done` gets an
    /// error message, or nothing, and may be called before this returns.
    void connect(const std::string& server, const std::string& username, const std::string& secret, std::function<void(const std::optional<std::string>& error)> done);
    void cancelSignIn();

    /// Forgets the credentials. The queue stays for the next connection unless discarded.
    void disconnect(bool discardQueue);

private:
    Submitter::Events events();
    std::string key(const char* suffix) const { return std::string("foo_scrobble.service_") + info_.id + "_" + suffix; }
    std::string saved(const char* suffix) const { return shared_.settings.store().getString(key(suffix), ""); }
    void save(const char* suffix, const std::string& value) { shared_.settings.store().setString(key(suffix), value); }
    std::string secretName() const { return std::string(info_.id) + "_token"; }

    void storeConnection(Connection connection);
    void applyConnection() { submitter.setConnection(enabled_ ? connection_ : Connection::None); }
    void useAuthFor(const std::string& server);
    void useCredentials(Credentials credentials);
    void dropCredentials();
    void authChanged();
    void credentialsRejected();

    std::string accountKey() const;
    std::string secretKey() const;
    bool ownsQueue() const;
    void activate();
    void finishActivating();
    void takeConnection();
    void refuseConnection();

    Connection connection_ = Connection::None;      // as saved; the submitter's is None while switched off
    bool enabled_ = false;
    std::string username_, server_;
    bool checking_ = false;                         // a token check runs
    std::uint64_t attempt_ = 0;                     // tells apart checks started one after another
    bool unverified_ = false;
    bool activating_ = false;                       // the question about the queue is on screen

    struct Browser {
        LastFmApi api;
        AuthFlow auth;
        Browser(const Shared& s, LastFmEndpoint endpoint) : api(s.http, s.executor, std::move(endpoint)), auth(api, s.http, s.executor, s.secrets, s.host) {}
    };
    // One for each server so far. The earlier ones stay for their replies: the plays of a batch wait for its own.
    std::vector<std::unique_ptr<Browser>> browsers_;
    AuthFlow* auth_ = nullptr;
    ObserverList<>::Token authToken_;
    TimerToken activation_;
    LifeToken life_;
};

JL_COMPONENT_END
