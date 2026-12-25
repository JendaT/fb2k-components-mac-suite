//
//  Account.cpp
//  foo_jl_scrobble_mac
//

#include "scrobble/Account.h"

#include "common/Codec.h"
#include "common/Text.h"
#include "scrobble/ListenBrainzProtocol.h"

JL_COMPONENT_BEGIN(scrobble)

static std::unique_ptr<TokenBackend> tokenBackendFor(const ServiceInfo& info, const Account::Shared& s) {
    switch (info.protocol) {
        case ServiceProtocol::ListenBrainz: return std::make_unique<ListenBrainzBackend>(s.serviceHttp, s.clock, info.maxBatch, s.client);
        case ServiceProtocol::AtProto: return std::make_unique<AtProtoBackend>(s.serviceHttp, s.clock, s.executor, s.client);
        case ServiceProtocol::Pleroma: return std::make_unique<PleromaBackend>(s.serviceHttp);
        case ServiceProtocol::LastFm:
        case ServiceProtocol::GnuFm: break;
    }
    return nullptr;
}

Account::Account(const ServiceInfo& info, const Shared& shared, std::shared_ptr<QueueFile> queueFile)
    : info_(info), shared_(shared), tokenBackend_(tokenBackendFor(info, shared)),
      browserBackend_(tokenBackend_ ? nullptr : std::make_unique<LastFmBackend>(shared.clock)),
      queue(shared.clock, shared.executor, std::move(queueFile)),
      submitter(tokenBackend_ ? static_cast<Backend&>(*tokenBackend_) : *browserBackend_, queue,
                TokenBucket(info.requestsPerSecond, info.burst, shared.clock->wall()), shared.clock, shared.executor, events()) {}

Submitter::Events Account::events() {
    const auto say = [this](const std::string& what) { shared_.log->line(std::string(info_.name) + ": " + what); };
    Submitter::Events e;
    e.stateChanged = [this, say] {
        const bool waits = submitter.state() == SubmitterState::Sleeping || submitter.state() == SubmitterState::Paused;
        if (waits && submitter.lastError()) say("will try again: " + submitter.lastError()->message);
        changed.notify();
    };
    e.needsSignIn = [this] { credentialsRejected(); };
    e.accepted = [this, say](std::int64_t accepted, std::int64_t ignored) {
        unverified_ = false;
        say(std::to_string(accepted) + " accepted, " + std::to_string(ignored) + " ignored");
        scrobbled.notify({accepted, ignored});
        changed.notify();
    };
    e.dropped = [say](std::size_t count, const std::optional<ApiError>& error) {
        say(std::to_string(count) + " dropped: " + (error ? error->message : "too old"));
    };
    return e;
}

// Saved settings

void Account::storeConnection(Connection connection) {
    connection_ = connection;
    shared_.settings.store().setInt(key("connection"), static_cast<std::int64_t>(connection));
}

void Account::setEnabled(bool enabled) {
    if (enabled_ == enabled) return;
    enabled_ = enabled;
    shared_.settings.store().setBool(key("enabled"), enabled);
    applyConnection();
}

// Start

void Account::start() {
    queue.load();
    enabled_ = shared_.settings.store().getBool(key("enabled"), true);
    const std::int64_t stored = shared_.settings.store().getInt(key("connection"), -1);
    connection_ = static_cast<Connection>(stored);  // for authChanged(), which hears of the stored session
    server_ = info_.server ? info_.server : saved("server");
    username_ = saved("username");

    bool hasCredentials = false;
    if (browserBackend_ && (info_.isLastFm() || stored > 0)) {
        if (!server_.empty()) {
            useAuthFor(server_);
            auth_->loadStoredSession();
            hasCredentials = auth_->isAuthenticated();
            if (hasCredentials) username_ = auth_->session()->username;
        }
    } else if (tokenBackend_ && stored > 0) {
        const Result<std::string> secret = shared_.secrets->load(secretName());
        useCredentials({server_, username_, secret ? secret.value() : "", saved("account_id")});
        hasCredentials = !tokenBackend_->credentials().secret.empty() && !server_.empty();
    }

    Connection connection = connection_;
    if (stored < 0) {
        // First run with separate services: keep what Last.fm had
        connection = hasCredentials ? Connection::Active : queue.pendingCount() > 0 ? Connection::NeedsSignIn : Connection::None;
        if (hasCredentials) save("queue_owner", accountKey());
    } else if (hasCredentials && queuedCount() > 0 && !ownsQueue()) {
        // foobar2000 ended while asking whose queue this is
        storeConnection(Connection::NeedsSignIn);
        applyConnection();
        activate();
        return;
    } else if (hasCredentials) {
        // Rejected ones are deleted, so these are good even if the Keychain
        // could not be read at the last launch
        connection = Connection::Active;
    } else if (connection == Connection::Active) {
        connection = Connection::NeedsSignIn;
    }
    storeConnection(connection);
    applyConnection();

    // Only Last.fm answers this for a session of ours
    if (info_.isLastFm() && hasCredentials) auth_->validate([](bool) {});
}

void Account::useCredentials(Credentials credentials) {
    server_ = credentials.server;
    username_ = credentials.username;
    tokenBackend_->setCredentials(std::move(credentials));
}

void Account::useAuthFor(const std::string& server) {
    if (auth_) {
        authToken_.reset();
        auth_->cancel();
    }
    if (info_.isLastFm()) {
        auth_ = &shared_.lastFmAuth;
        browserBackend_->setApi(shared_.lastFm);
    } else {
        Browser& browser = *browsers_.emplace_back(std::make_unique<Browser>(shared_, LastFmEndpoint::gnuFm(server, info_.id)));
        auth_ = &browser.auth;
        browserBackend_->setApi(browser.api);
    }
    authToken_ = auth_->changed.add([this] { authChanged(); });
}

// Connecting

/// Whose plays these are: account and server
std::string Account::accountKey() const { return text::lower(username_) + "@" + server_; }

/// Recognises the same token without storing it; for servers that don't name the account
std::string Account::secretKey() const {
    if (!tokenBackend_ || tokenBackend_->credentials().secret.empty()) return {};
    const std::string& secret = tokenBackend_->credentials().secret;
    const Sha256 digest = sha256({reinterpret_cast<const std::uint8_t*>(secret.data()), secret.size()});
    return hexLower(ByteView(digest).first(6));
}

bool Account::ownsQueue() const {
    const std::string owner = saved("queue_owner");
    if (owner.empty()) return true;                 // collected before owners were recorded
    if (!username_.empty() && owner == accountKey()) return true;
    const std::string secret = secretKey();
    return !secret.empty() && secret == saved("queue_secret");
}

/// Credentials are in place: settle whose queue it is, then submit
void Account::activate() {
    if (activating_) return;                        // sign-in changes keep arriving meanwhile
    activating_ = true;
    activation_ = shared_.executor->after(Millis(0), [this] {
        activation_.reset();
        finishActivating();
    }, WhileTracking::Wait);
}

void Account::finishActivating() {
    if (queuedCount() == 0 || ownsQueue()) {
        takeConnection();
        return;
    }
    Prompt question;
    question.title = std::to_string(queuedCount()) + " queued scrobbles may belong to another " + info_.name + " account.";
    question.message = "Send them to " + (username_.empty() ? std::string("the account you just connected") : username_) + ", or discard them?";
    question.buttons = {"Send", "Discard"};
    question.warning = true;
    shared_.prompts->ask(std::move(question), life_.guard([this](int button) {
        if (button != 0 && button != 1) {
            refuseConnection();
            return;
        }
        if (button == 1) submitter.discardQueue();
        takeConnection();
    }));
}

/// The question was closed without an answer. Without the new credentials the
/// plays stay their owner's, and the next sign-in asks again.
void Account::refuseConnection() {
    activating_ = false;
    if (connection_ == Connection::Active) storeConnection(Connection::NeedsSignIn);
    applyConnection();
    dropCredentials();
    changed.notify();
}

void Account::takeConnection() {
    activating_ = false;
    // Disconnected meanwhile
    if (browserBackend_ ? !auth_->isAuthenticated() : tokenBackend_->credentials().secret.empty()) return;

    if (connection_ == Connection::None && !enabled_) {
        enabled_ = true;
        shared_.settings.store().setBool(key("enabled"), true);
    }
    save("queue_owner", accountKey());
    save("queue_secret", secretKey());
    save("username", username_);
    if (!info_.server) save("server", server_);
    storeConnection(Connection::Active);
    applyConnection();
}

void Account::connect(const std::string& typedServer, const std::string& username, const std::string& typedSecret,
                      std::function<void(const std::optional<std::string>& error)> done) {
    std::string server = info_.server ? info_.server : "";
    if (info_.needsServer()) {
        const std::optional<std::string> normalized = normalizedServer(typedServer, info_.pathSuffix ? info_.pathSuffix : "");
        if (!normalized) {
            done("Enter the full address, starting with https:// or http://.");
            return;
        }
        if (isServerInsecure(*normalized)) {
            done("macOS allows unencrypted http:// only on the local network. Use https:// for this address.");
            return;
        }
        server = *normalized;
    }

    if (browserBackend_) {
        if (!auth_ || server != server_) {
            dropCredentials();
            server_ = server;
            useAuthFor(server);
        }
        auth_->start(nullptr);
        done(std::nullopt);
        return;
    }

    const std::string secret(text::trim(typedSecret));
    if (secret.empty()) {
        done("Enter the " + text::lower(info_.secretLabel) + ".");
        return;
    }

    const std::uint64_t attempt = ++attempt_;
    checking_ = true;
    changed.notify();
    tokenBackend_->check(server, username, secret, life_.guard([this, attempt, server, secret, done = std::move(done)](const SignInResult& result) {
        if (attempt != attempt_) return;            // cancelled
        checking_ = false;
        std::optional<std::string> message = result.errorMessage;
        if (!message && !shared_.secrets->save(secretName(), secret)) message = "The token could not be saved in the Keychain.";
        if (message) {
            changed.notify();
            done(message);
            return;
        }
        unverified_ = result.unverified;
        useCredentials({result.server.value_or(server), result.username.value_or(""), secret, result.accountId.value_or("")});
        save("account_id", result.accountId.value_or(""));
        // teal.fm's server is looked up, not typed, but has to be kept
        save("server", server_);
        activate();
        done(std::nullopt);
    }));
}

void Account::cancelSignIn() {
    ++attempt_;
    checking_ = false;
    if (auth_) auth_->cancel();
    changed.notify();
}

void Account::authChanged() {
    if (auth_->isAuthenticated()) {
        // Also told when only the profile picture changed
        if (connection_ != Connection::Active || username_ != auth_->session()->username) {
            username_ = auth_->session()->username;
            activate();
            return;
        }
    } else if (auth_->state() == AuthState::NotAuthenticated && connection_ == Connection::Active) {
        // Signed out by a rejected session; an explicit sign-out clears the connection first
        storeConnection(Connection::NeedsSignIn);
        applyConnection();
        return;
    }
    changed.notify();
}

void Account::credentialsRejected() {
    storeConnection(Connection::NeedsSignIn);
    dropCredentials();
    changed.notify();
}

void Account::dropCredentials() {
    if (auth_) auth_->signOut();
    if (!tokenBackend_) return;
    (void)shared_.secrets->erase(secretName());
    Credentials credentials = tokenBackend_->credentials();
    credentials.secret.clear();
    tokenBackend_->setCredentials(std::move(credentials));
}

void Account::disconnect(bool discardQueue) {
    cancelSignIn();
    storeConnection(Connection::None);
    applyConnection();
    dropCredentials();
    if (discardQueue) submitter.discardQueue();
    unverified_ = false;
    changed.notify();
}

// Status

bool Account::isSigningIn() const {
    if (checking_) return true;
    if (!auth_) return false;
    const AuthState state = auth_->state();
    return state == AuthState::RequestingToken || state == AuthState::WaitingForApproval || state == AuthState::ExchangingToken;
}

std::string Account::statusText() const {
    if (checking_ || (auth_ && auth_->state() == AuthState::RequestingToken)) return "Connecting...";
    if (isSigningIn()) return "Approve in the browser";
    if (auth_ && auth_->state() == AuthState::Error) return auth_->errorMessage().value_or("Sign-in failed");
    if (connection_ == Connection::None) return "Not connected";

    const std::size_t waiting = queuedCount();
    const std::string queued = waiting > 0 ? ", " + std::to_string(waiting) + " queued" : "";
    const std::optional<ApiError>& error = submitter.lastError();
    if (connection_ == Connection::NeedsSignIn) return "Sign-in needed" + queued + (error ? ": " + error->message : "");
    if (!enabled_) return "Off" + queued;
    if (error && (submitter.state() == SubmitterState::Paused || submitter.state() == SubmitterState::Sleeping)) return error->message + queued;

    std::string who = username_.empty() ? "Connected" : "Connected as " + username_;
    if (unverified_) who = "Saved; checked with the next scrobble";
    if (submitter.sessionCount() > 0) who += ", " + std::to_string(submitter.sessionCount()) + " sent";
    return who + queued;
}

JL_COMPONENT_END
