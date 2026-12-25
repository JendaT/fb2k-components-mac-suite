//
//  TokenBackends.cpp
//  foo_jl_scrobble_mac
//

#include "scrobble/TokenBackends.h"

#include "scrobble/AtProtoProtocol.h"
#include "scrobble/ListenBrainzProtocol.h"
#include "scrobble/ReplyValues.h"

JL_COMPONENT_BEGIN(scrobble)

using Outcome = SubmitResult::Outcome;

static SubmitResult noReply(std::optional<ApiError> error) { return SubmitResult::failed(Outcome::Retry, std::move(error)); }

static SubmitResult notFollowed(const ServiceReply& reply) {
    return SubmitResult::failed(Outcome::Pause, serverError(reply.status, reply.redirectMessage()));
}

/// Without a reply, or with a redirect in its place
static std::optional<SubmitResult> unanswered(const ServiceReply& reply) {
    if (reply.status == 0) return noReply(reply.error);
    if (reply.isRedirect()) return notFollowed(reply);
    return std::nullopt;
}

static std::string statusText(int status) { return " (HTTP " + std::to_string(status) + ")."; }

// ListenBrainz

void ListenBrainzBackend::send(const Json& json, std::size_t count, SubmitDone done) {
    const std::string authorization = "Token " + credentials_.secret;
    http_.send(credentials_.server + "/1/submit-listens", authorization, json, [this, count, done = std::move(done)](const ServiceReply& reply) {
        if (const auto result = unanswered(reply)) {
            done(*result);
            return;
        }
        const SubmitResult result = ListenBrainz::resultFor(reply, count);
        if (result.outcome == Outcome::Accepted) rejectedSince_.reset();
        if (result.outcome != Outcome::NeedsSignIn) {
            done(result);
            return;
        }
        http_.send(credentials_.server + "/1/validate-token", "Token " + credentials_.secret, std::nullopt, [this, result, done](const ServiceReply& answer) {
            using ListenBrainz::TokenCheck;
            TokenCheck check = ListenBrainz::tokenReplyFor(answer).check;
            if (check == TokenCheck::Valid) rejectedSince_.reset();
            if (check == TokenCheck::Invalid) {
                const WallTime now = clock_->wall();
                if (!rejectedSince_) rejectedSince_ = now;
                check = ListenBrainz::checkRejectedFor(check, unixSeconds(now) - unixSeconds(*rejectedSince_));
                if (check == TokenCheck::Invalid) rejectedSince_.reset();
            }
            done(ListenBrainz::resultForRejection(result, check));
        });
    });
}

void ListenBrainzBackend::submit(const std::vector<Track>& tracks, SubmitDone done) {
    send(ListenBrainz::submission(tracks, client_), tracks.size(), std::move(done));
}

void ListenBrainzBackend::sendNowPlaying(const Track& track, SubmitDone done) {
    send(ListenBrainz::nowPlaying(track, client_), 1, std::move(done));
}

void ListenBrainzBackend::check(const std::string& server, const std::string&, const std::string& secret, SignInDone done) {
    http_.send(server + "/1/validate-token", "Token " + secret, std::nullopt, [server, done = std::move(done)](const ServiceReply& reply) {
        if (const auto result = unanswered(reply)) {
            done(SignInResult::failure(result->error->message));
            return;
        }
        ListenBrainz::TokenReply token = ListenBrainz::tokenReplyFor(reply);
        if (token.check == ListenBrainz::TokenCheck::Invalid) {
            done(SignInResult::failure("The server rejected this token."));
            return;
        }
        // listenbrainz.org may answer with a bot check instead of JSON. Anywhere
        // else a web page means the address is wrong.
        const bool unknown = token.check == ListenBrainz::TokenCheck::Unknown;
        const bool mayBeBotCheck = reply.status == 200 && server == "https://api.listenbrainz.org";
        if (unknown && !mayBeBotCheck) {
            done(SignInResult::failure("No ListenBrainz service at this address" + statusText(reply.status)));
            return;
        }
        done({{}, std::move(token.username), unknown, {}, {}});
    });
}

// teal.fm

void AtProtoBackend::setCredentials(Credentials credentials) {
    TokenBackend::setCredentials(std::move(credentials));
    accessToken_.clear();
}

void AtProtoBackend::openSession(const std::string& server, const std::string& identifier, const std::string& password,
                                 std::function<void(const Session& session, const std::optional<SubmitResult>& failure)> done) {
    Json login = Json::object();
    login.set("identifier", Json::string(identifier));
    login.set("password", Json::string(password));
    http_.send(server + "/xrpc/com.atproto.server.createSession", std::nullopt, login, [this, done = std::move(done)](const ServiceReply& reply) {
        if (const auto result = unanswered(reply)) {
            done({}, result);
            return;
        }
        const Json json = reply.object();
        const Session session{textIn(json, "accessJwt").value_or(""), textIn(json, "did").value_or("")};
        if (reply.status == 200 && !session.accessToken.empty() && !session.did.empty()) done(session, std::nullopt);
        else done({}, AtProto::resultFor(reply.status == 400 ? 401 : reply.status, json, reply.headers, clock_->wall()));
    });
}

void AtProtoBackend::submit(const std::vector<Track>& tracks, SubmitDone done) {
    const std::optional<Json> record = AtProto::playRecord(tracks.front(), client_);
    if (!record) {
        // Completing inside the call would recurse through a queue of these
        executor_->postMain(life_.guard([done = std::move(done)] {
            done(SubmitResult::failed(Outcome::Drop, serverError(0, "Artist or title too long for teal.fm")));
        }));
        return;
    }
    write(*record, AtProto::recordKey(tracks.front()), true, std::move(done));
}

void AtProtoBackend::write(const Json& record, const std::string& key, bool mayRenew, SubmitDone done) {
    if (accessToken_.empty()) {
        const std::string secret = credentials_.secret;
        openSession(credentials_.server, credentials_.accountId.empty() ? credentials_.username : credentials_.accountId, secret,
                    [this, record, key, secret, done = std::move(done)](const Session& session, const std::optional<SubmitResult>& failure) {
            if (failure) {
                done(*failure);
                return;
            }
            if (secret != credentials_.secret) {    // reconnected meanwhile
                done(noReply(std::nullopt));
                return;
            }
            accessToken_ = session.accessToken;
            credentials_.accountId = session.did;
            write(record, key, false, done);
        });
        return;
    }

    Json request = Json::object();
    request.set("repo", Json::string(credentials_.accountId));
    request.set("collection", Json::string(record.stringOr("$type")));
    request.set("rkey", Json::string(key));
    request.set("record", record);
    http_.send(credentials_.server + "/xrpc/com.atproto.repo.putRecord", "Bearer " + accessToken_, request,
               [this, record, key, mayRenew, done = std::move(done)](const ServiceReply& reply) {
        if (const auto result = unanswered(reply)) {
            done(*result);
            return;
        }
        const Json json = reply.object();
        if (mayRenew && AtProto::needsNewSession(reply.status, json)) {
            accessToken_.clear();
            write(record, key, false, done);
            return;
        }
        done(AtProto::resultFor(reply.status, json, reply.headers, clock_->wall()));
    });
}

// Every update would be a write to the user's public account
void AtProtoBackend::sendNowPlaying(const Track&, SubmitDone done) { done(SubmitResult::acceptedCount(0, 0)); }

void AtProtoBackend::check(const std::string&, const std::string& username, const std::string& secret, SignInDone done) {
    const std::optional<std::string> name = AtProto::handleFrom(username);
    if (!name) {
        done(SignInResult::failure("Enter the full handle, such as name.bsky.social."));
        return;
    }

    // Handle -> account id -> the server that hosts the account
    const std::string lookup = "https://public.api.bsky.app/xrpc/com.atproto.identity.resolveHandle?handle=" + *name;
    http_.send(lookup, std::nullopt, std::nullopt, [this, handle = *name, secret, done = std::move(done)](const ServiceReply& reply) {
        if (reply.status == 0) {
            done(SignInResult::failure(reply.error->message));
            return;
        }
        const std::string did = textIn(reply.object(), "did").value_or("");
        const std::optional<std::string> identity = AtProto::identityUrl(did);
        if (!identity) {
            done(SignInResult::failure("No account with this handle was found."));
            return;
        }
        http_.send(*identity, std::nullopt, std::nullopt, [this, handle, did, secret, done](const ServiceReply& document) {
            const std::optional<std::string> host = AtProto::serverFromIdentity(document.object(), did, handle);
            if (!host) {
                done(SignInResult::failure("The account's server could not be found."));
                return;
            }
            openSession(*host, did, secret, [handle, did, host, done](const Session&, const std::optional<SubmitResult>& failure) {
                if (!failure) done({{}, handle, false, did, host});
                else done(SignInResult::failure(failure->outcome == Outcome::NeedsSignIn ? "The handle or app password is wrong." : failure->error->message));
            });
        });
    });
}

// Pleroma

void PleromaBackend::submit(const std::vector<Track>& tracks, SubmitDone done) {
    const Track& track = tracks.front();
    Json json = Json::object();
    json.set("artist", Json::string(track.artist));
    json.set("title", Json::string(track.title));
    if (track.album && !track.album->empty()) json.set("album", Json::string(*track.album));
    if (track.duration > 0) json.set("length", Json::integer(track.duration * 1000));

    http_.send(credentials_.server + "/api/v1/pleroma/scrobble", "Bearer " + credentials_.secret, json, [done = std::move(done)](const ServiceReply& reply) {
        // The play may have arrived. It has no time or id the server could
        // recognise a repeat by, so sending again could post it twice.
        if (reply.status == 0 && reply.mayHaveArrived) {
            done(SubmitResult::failed(Outcome::Drop, reply.error));
            return;
        }
        if (const auto result = unanswered(reply)) {
            done(*result);
            return;
        }
        const Json answer = reply.object();
        if (reply.status == 200 && answer.find("title")) {
            done(SubmitResult::acceptedCount(1, 0));
            return;
        }
        Outcome outcome = Outcome::Retry;
        if (reply.status == 401 || reply.status == 403) outcome = Outcome::NeedsSignIn;
        else if (reply.status == 404 || isWebPage(reply.body)) outcome = Outcome::Pause;
        else if (reply.status == 400 || reply.status == 422) outcome = Outcome::Drop;
        done(SubmitResult::failed(outcome, serverError(reply.status, notEmpty(textIn(answer, "error")).value_or("HTTP " + std::to_string(reply.status)))));
    });
}

// No such call
void PleromaBackend::sendNowPlaying(const Track&, SubmitDone done) { done(SubmitResult::acceptedCount(0, 0)); }

void PleromaBackend::check(const std::string& server, const std::string&, const std::string& secret, SignInDone done) {
    http_.send(server + "/api/v1/accounts/verify_credentials", "Bearer " + secret, std::nullopt, [done = std::move(done)](const ServiceReply& reply) {
        if (reply.status == 0) {
            done(SignInResult::failure(reply.error->message));
            return;
        }
        if (reply.status == 401 || reply.status == 403) {
            done(SignInResult::failure("The server rejected this token."));
            return;
        }
        std::optional<std::string> name = notEmpty(textIn(reply.object(), "acct"));
        if (reply.status != 200 || !name) {
            done(SignInResult::failure("No Pleroma server at this address" + statusText(reply.status)));
            return;
        }
        done({{}, std::move(name), false, {}, {}});
    });
}

JL_COMPONENT_END
