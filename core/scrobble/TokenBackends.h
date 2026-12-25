//
//  TokenBackends.h
//  foo_jl_scrobble_mac
//
//  The services that the user connects with a token or an app password
//

#pragma once

#include "scrobble/Backend.h"
#include "scrobble/ServiceHttp.h"

JL_COMPONENT_BEGIN(scrobble)

struct SignInResult {
    std::optional<std::string> errorMessage;        // none when connected
    std::optional<std::string> username;            // when the server gave one
    /// Saved, but the server didn't confirm the token; the first scrobble will
    bool unverified = false;
    /// The service's permanent name for the account; the username may change
    std::optional<std::string> accountId;
    /// Replaces the server the user typed, when the service looks it up
    std::optional<std::string> server;

    static SignInResult failure(std::string message) { return {std::move(message), {}, false, {}, {}}; }
};
using SignInDone = std::function<void(const SignInResult&)>;

/// Address and credentials of the connected account; empty: none
struct Credentials {
    std::string server, username, secret, accountId;
};

class TokenBackend : public Backend {
public:
    const Credentials& credentials() const { return credentials_; }
    virtual void setCredentials(Credentials credentials) { credentials_ = std::move(credentials); }
    /// Checks credentials without changing those above. The answer may come before the call returns.
    virtual void check(const std::string& server, const std::string& username, const std::string& secret, SignInDone done) = 0;

protected:
    Credentials credentials_;
};

class ListenBrainzBackend final : public TokenBackend {
public:
    /// maxBatch above 1 only for servers known to read the whole batch: Rocksky
    /// skips batches and Maloja stops at the first duplicate
    ListenBrainzBackend(ServiceHttp& http, std::shared_ptr<Clock> clock, std::size_t maxBatch, ClientInfo client)
        : http_(http), clock_(std::move(clock)), maxBatch_(maxBatch), client_(std::move(client)) {}

    std::size_t maxBatch() const override { return maxBatch_; }
    void submit(const std::vector<Track>& tracks, SubmitDone done) override;
    void sendNowPlaying(const Track& track, SubmitDone done) override;
    void check(const std::string& server, const std::string& username, const std::string& secret, SignInDone done) override;

private:
    void send(const Json& json, std::size_t count, SubmitDone done);

    ServiceHttp& http_;
    std::shared_ptr<Clock> clock_;
    const std::size_t maxBatch_;
    const ClientInfo client_;
    std::optional<WallTime> rejectedSince_;         // first 401 since the token last worked
};

/// teal.fm. The secret is an app password; the username is the handle.
class AtProtoBackend final : public TokenBackend {
public:
    AtProtoBackend(ServiceHttp& http, std::shared_ptr<Clock> clock, std::shared_ptr<Executor> executor, ClientInfo client)
        : http_(http), clock_(std::move(clock)), executor_(std::move(executor)), client_(std::move(client)) {}

    void setCredentials(Credentials credentials) override;
    std::size_t maxBatch() const override { return 1; }
    void submit(const std::vector<Track>& tracks, SubmitDone done) override;
    void sendNowPlaying(const Track& track, SubmitDone done) override;
    void check(const std::string& server, const std::string& username, const std::string& secret, SignInDone done) override;

private:
    struct Session { std::string accessToken, did; };
    void openSession(const std::string& server, const std::string& identifier, const std::string& password,
                     std::function<void(const Session& session, const std::optional<SubmitResult>& failure)> done);
    void write(const Json& record, const std::string& key, bool mayRenew, SubmitDone done);

    ServiceHttp& http_;
    std::shared_ptr<Clock> clock_;
    std::shared_ptr<Executor> executor_;
    const ClientInfo client_;
    std::string accessToken_;                       // lasts a few hours; a new one needs the app password
    LifeToken life_;
};

class PleromaBackend final : public TokenBackend {
public:
    explicit PleromaBackend(ServiceHttp& http) : http_(http) {}

    std::size_t maxBatch() const override { return 1; }
    // The API stamps a play with the time it arrives, so a late one would be wrong
    double maxTrackAge() const override { return 10 * 60; }
    void submit(const std::vector<Track>& tracks, SubmitDone done) override;
    void sendNowPlaying(const Track& track, SubmitDone done) override;
    void check(const std::string& server, const std::string& username, const std::string& secret, SignInDone done) override;

private:
    ServiceHttp& http_;
};

JL_COMPONENT_END
