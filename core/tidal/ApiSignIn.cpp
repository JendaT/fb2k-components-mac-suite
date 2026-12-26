//
//  ApiSignIn.cpp
//
//  The sign-in requests of ApiClient. They go around the request pipeline:
//  there is no session yet, or it is the one being replaced.
//

#include "tidal/ApiClient.h"

#include "common/Numbers.h"
#include "common/Text.h"
#include "common/Url.h"
#include "tidal/ApiUrls.h"
#include "tidal/JsonValues.h"
#include "tidal/TextRules.h"
#include "tidal/TidalLog.h"
#include <algorithm>
#include <iterator>

JL_COMPONENT_BEGIN(tidal)
namespace {

std::string http(int status) { return "HTTP " + std::to_string(status); }

Failure networkFailure(const Error &error) { return {ErrorCode::NetworkFailure, error.message}; }

Failure invalidJson() { return {ErrorCode::InvalidResponse, "Invalid JSON response"}; }

/// The text of an "error" that is one.
std::string oauthError(const std::optional<Json> &json) { return json ? json->stringOr("error") : ""; }

/// As the log shows any value.
std::string shownValue(const Json &value) { return value.isNull() ? "<null>" : idOf(&value); }

/// TIDAL returns these bare ("link.tidal.com/ABCDE"), and an address without a
/// scheme cannot be opened. Missing when it is no address at all.
OptionalText absoluteUrl(const Json *value) {
    const auto text = nonEmptyTextOf(value);
    if (!text) return std::nullopt;
    return url::cleanLikeNSURL(text->find("://") != std::string::npos ? *text : "https://" + *text);
}

double secondsOf(const Json *value, double otherwise) {
    if (!value) return otherwise;
    if (const std::string *text = value->asString()) return num::leadingDouble(*text);
    return value->numberAsDouble().value_or(otherwise);
}

/// A failed exchange. Only transport trouble, 429 and 5xx leave the code worth
/// trying again. The text names the OAuth error and numeric sub_status only:
/// a free-text error_description could echo the code back, and this is logged.
Failure exchangeFailure(int status, const Bytes &body) {
    const auto json = objectIn(body);
    std::string detail = http(status);
    const std::string *error = json && json->find("error") ? json->find("error")->asString() : nullptr;
    if (error && text::utf16Length(*error) <= 64) detail += ", " + *error;
    if (const Json *subStatus = json ? json->find("sub_status") : nullptr; isNumber(subStatus)) {
        detail += " (" + subStatus->numberString().value_or("") + ")";
    }
    const ErrorCode code = status == 429 ? ErrorCode::RateLimited : status >= 500 ? ErrorCode::ServerError : ErrorCode::InvalidGrant;
    return {code, std::move(detail)};
}

}

void ApiClient::postForm(std::string_view path, const FormFields &fields, HttpDone done) const {
    const std::string body = formBody(fields);
    context_->send({.method = "POST",
                    .url = std::string(kAuthBaseUrl) + std::string(path),
                    .headers = {{"Content-Type", "application/x-www-form-urlencoded"}},
                    .body = Bytes(body.begin(), body.end())},
                   CancelToken(), std::move(done));
}

void ApiClient::requestDeviceCode(Done<DeviceCode> done) const {
    logDebug("Requesting device code...");
    postForm(kDeviceAuthPath,
             {{"client_id", std::string(kClientId)}, {"client_secret", std::string(kClientSecret)}, {"scope", std::string(kOAuthScopes)}},
             [done = std::move(done)](const Result<HttpResponse> &result) {
                 if (!result) {
                     logError(("Device code request failed: " + result.error().message).c_str());
                     return done(nullptr, networkFailure(result.error()));
                 }
                 const HttpResponse &response = result.value();
                 if (response.status != 200) {
                     logError(("Device code request failed with status: " + std::to_string(response.status)).c_str());
                     return done(nullptr, Failure{ErrorCode::ServerError, http(response.status)});
                 }
                 const auto json = objectIn(response.body);
                 if (!json) return done(nullptr, invalidJson());

                 const auto deviceCode = textOf(json->find("deviceCode")), userCode = textOf(json->find("userCode"));
                 auto address = absoluteUrl(json->find("verificationUri"));
                 if (!deviceCode || !userCode || !address) {
                     return done(nullptr, Failure{ErrorCode::InvalidResponse, "Missing required fields"});
                 }
                 const DeviceCode code{*deviceCode,
                                       *userCode,
                                       *std::move(address),
                                       absoluteUrl(json->find("verificationUriComplete")),
                                       secondsOf(json->find("expiresIn"), 300),
                                       secondsOf(json->find("interval"), kDeviceCodePollInterval)};
                 logDebug("Got device code response");
                 done(&code, std::nullopt);
             });
}

void ApiClient::pollForToken(const std::string &deviceCode, Done<Session> done) const {
    postForm(kTokenPath,
             {{"client_id", std::string(kClientId)},
              {"client_secret", std::string(kClientSecret)},
              {"device_code", deviceCode},
              {"grant_type", "urn:ietf:params:oauth:grant-type:device_code"},
              {"scope", std::string(kOAuthScopes)}},
             [context = context_, done = std::move(done)](const Result<HttpResponse> &result) {
                 if (!result) return done(nullptr, networkFailure(result.error()));
                 const HttpResponse &response = result.value();
                 const auto json = objectIn(response.body);
                 if (response.status == 400) {
                     const std::string error = oauthError(json);
                     if (error == "authorization_pending") {
                         return done(nullptr, Failure{ErrorCode::DeviceCodePending, "Waiting for user authorization"});
                     }
                     if (error == "expired_token") return done(nullptr, Failure{ErrorCode::DeviceCodeExpired, "Device code expired"});
                     if (error == "access_denied") {
                         return done(nullptr, Failure{ErrorCode::AuthorizationDenied, "User denied authorization"});
                     }
                 }
                 if (response.status != 200) return done(nullptr, Failure{ErrorCode::ServerError, http(response.status)});
                 if (!json) return done(nullptr, invalidJson());

                 const auto session = readTokenAnswer(*json, ClientKind::DeviceCode, context->now());
                 if (!session) return done(nullptr, Failure{ErrorCode::InvalidResponse, "Failed to parse token response"});
                 context->services.limiter->recordSuccess();
                 logInfo("Successfully obtained access token");
                 done(&*session, std::nullopt);
             });
}

void ApiClient::refreshToken(Done<Session> done) const {
    // The session may be swapped meanwhile. The client is chosen from this one,
    // never from a later one.
    auto current = context_->session();
    if (!current) return done(nullptr, Failure{ErrorCode::NotAuthenticated, "No refresh token available"});
    const ClientKind kind = current->clientKind;
    postRefresh(std::move(current), kind, false, std::move(done));
}

// A refresh token only refreshes with the client that issued it. The fallback
// is a safety net for a session whose stored kind is wrong; the kind that
// worked travels with the new session from then on.
void ApiClient::postRefresh(std::shared_ptr<const Session> current, ClientKind kind, bool isFallback, Done<Session> done) const {
    const std::string client(clientLogName(kind));
    logInfo(("Token refresh: using the " + client + " client" +
             (isFallback ? " (retry after the other client was refused)" : "")).c_str());
    const FormFields fields = refreshFields(current->refreshToken, kind);
    postForm(kTokenPath, fields, [self = *this, current = std::move(current), kind, client, isFallback, done = std::move(done)](
                                     const Result<HttpResponse> &result) {
        if (!result) return done(nullptr, networkFailure(result.error()));
        const HttpResponse &response = result.value();
        const auto json = objectIn(response.body);
        if (response.status != 200) {
            // The caller must be able to tell a rejected grant (wipe the
            // session, ask for a new sign-in) from a 503 or a 429 (keep it and
            // retry). Else one flaky minute costs the stored session.
            const std::string error = oauthError(json);
            std::string detail = http(response.status);
            if (json) {
                const bool isText = json->find("error") && json->find("error")->asString();
                const Json *why = json->find("error_description");
                if (!why) why = json->find("sub_status");
                detail += " (" + (isText ? error : "unknown") + ": " + (why ? shownValue(*why) : "") + ")";
            }
            logError(("Token refresh " + detail + " (" + client + " client)").c_str());

            const bool isRefusal = response.status == 400 || response.status == 401;
            if (isRefusal && !isFallback && (error == "invalid_client" || error == "unauthorized_client")) {
                return self.postRefresh(current, otherClientKind(kind), true, done);
            }
            // The five codes TIDAL's Auth.md names as logout triggers. Anything
            // else -- including every 5xx and 429 -- stays recoverable.
            // An answer may come while exit() runs, so this needs no destructor.
            static constexpr std::string_view kTerminal[] = {"invalid_grant", "unauthorized_client", "invalid_request",
                                                             "access_denied", "invalid_client"};
            const bool isTerminal = isRefusal && std::ranges::find(kTerminal, error) != std::end(kTerminal);
            return done(nullptr, Failure{isTerminal ? ErrorCode::InvalidGrant : ErrorCode::TokenRefreshFailed, detail});
        }
        if (!json) return done(nullptr, invalidJson());

        const WallTime now = self.context_->now();
        const auto session = readRefreshAnswer(*json, *current, kind, now);
        if (!session) return done(nullptr, Failure{ErrorCode::InvalidResponse, "Missing access token"});
        if (isFallback) {
            logInfo(("Token refresh: the " + client + " client worked; the session refreshes with it from now on").c_str());
        }
        self.context_->services.limiter->recordSuccess();
        logDebug("Token refreshed, expires in " + num::fixed(unixSeconds(session->expiry) - unixSeconds(now), 0) + "s");
        done(&*session, std::nullopt);
    });
}

void ApiClient::exchangeCode(std::string_view code, const PkceState &state, Done<Session> done) const {
    logInfo("Browser sign-in: exchanging the authorization code");
    postForm(kTokenPath, exchangeFields(code, state), [self = *this, done = std::move(done)](const Result<HttpResponse> &result) {
        if (!result) {
            logError(("Browser sign-in: token request failed: " + result.error().message).c_str());
            return done(nullptr, networkFailure(result.error()));
        }
        const HttpResponse &response = result.value();
        if (response.status != 200) {
            const Failure failure = exchangeFailure(response.status, response.body);
            logError(("Browser sign-in: token exchange failed (" + failure.message + ")").c_str());
            return done(nullptr, failure);
        }
        const auto json = objectIn(response.body);
        const auto session = json ? readTokenAnswer(*json, ClientKind::Pkce, self.context_->now()) : std::nullopt;
        if (!session) {
            logError("Browser sign-in: token response had no tokens");
            return done(nullptr, Failure{ErrorCode::InvalidResponse, "TIDAL's answer had no tokens"});
        }
        self.context_->services.limiter->recordSuccess();
        if (!session->userId.value_or("").empty() && !session->countryCode.value_or("").empty()) return done(&*session, std::nullopt);
        // python-tidal reads both from GET /sessions after the exchange.
        self.fillFromSessions(*session, done);
    });
}

void ApiClient::fillFromSessions(Session session, Done<Session> done) const {
    logInfo("Browser sign-in: reading userId and countryCode from /v1/sessions");
    HttpRequest request{.url = std::string(kApiBaseUrl) + "/v1/sessions",
                        .headers = {{"Authorization", "Bearer " + session.accessToken}, {"Accept", "application/json"}},
                        .body = {}};
    context_->send(std::move(request), CancelToken(), [session = std::move(session), done = std::move(done)](
                                                          const Result<HttpResponse> &result) {
        const auto json = result && result.value().status == 200 ? objectIn(result.value().body) : std::nullopt;
        const Session filled = readSessionsAnswer(json ? &*json : nullptr, session).value_or(session);
        if (filled.userId.value_or("").empty()) {
            // Without a userId favourites and playlists cannot be addressed.
            const std::string why = result ? http(result.value().status) : result.error().message;
            logError(("Browser sign-in: /v1/sessions gave no userId (" + why + ")").c_str());
            return done(nullptr, Failure{ErrorCode::InvalidResponse, "TIDAL did not say which account signed in"});
        }
        done(&filled, std::nullopt);
    });
}

JL_COMPONENT_END
