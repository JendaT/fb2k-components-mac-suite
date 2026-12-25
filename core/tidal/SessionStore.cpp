//
//  SessionStore.cpp
//

#include "tidal/SessionStore.h"

#include "common/Json.h"
#include "common/Text.h"
#include "tidal/JsonValues.h"
#include "tidal/TidalLog.h"
#include <algorithm>

JL_COMPONENT_BEGIN(tidal)

// 1 January of the year 1.
static const WallTime kLongAgo = fromUnixSeconds(-62135769600.0);

std::string refreshSecret(std::string_view token, ClientKind kind) {
    Json object = Json::object();
    object.set("kind", Json::string(kind == ClientKind::Pkce ? "pkce" : "device"));
    object.set("rt", Json::string(std::string(token)));
    return writeJson(object);
}

std::optional<RefreshToken> readRefreshSecret(std::string_view secret) {
    if (secret.empty()) return std::nullopt;
    // Refresh tokens are opaque strings or JWTs, never a JSON object, so a
    // leading '{' is what tells the two formats apart.
    const auto json = secret.starts_with('{') ? parseJson(secret) : Result<Json>(Json());
    if (!json || !json.value().asObject()) return RefreshToken{std::string(secret), ClientKind::DeviceCode};
    auto token = nonEmptyTextOf(json.value().find("rt"));
    if (!token) return std::nullopt;
    return RefreshToken{*std::move(token), json.value().stringOr("kind") == "pkce" ? ClientKind::Pkce : ClientKind::DeviceCode};
}

SessionStore::SessionStore(std::shared_ptr<SecretStore> secrets, std::shared_ptr<DetailStore> details, std::string place)
    : secrets_(std::move(secrets)), details_(std::move(details)), place_(std::move(place)) {}

OptionalText SessionStore::loadSecret(std::string_view name) const {
    const auto secret = secrets_->load(std::string(name));
    if (!secret || !jl::text::isValidUtf8(secret.value())) return std::nullopt;
    return secret.value();
}

bool SessionStore::saveSecret(std::string_view name, const std::string &secret) const {
    // The store would take it for an order to erase; what is there stays.
    if (secret.empty()) return true;
    const Status saved = secrets_->save(std::string(name), secret);
    if (!saved) logError(("AuthService: " + std::string(name) + " not stored (" + saved.error().message + ")").c_str());
    return static_cast<bool>(saved);
}

void SessionStore::setString(const char *key, const OptionalText &value) const {
    if (value) details_->setString(key, *value);
    else details_->erase(key);
}

std::optional<Session> SessionStore::load(const std::function<OptionalText()> &systemCountry, WallTime now) const {
    OptionalText countryCode = details_->getString(kCountryCodeKey);
    if (countryCode.value_or("").empty()) {
        countryCode = systemCountry();
        if (!countryCode.value_or("").empty()) {
            logDebug("Using system locale countryCode: " + *countryCode);
            details_->setString(kCountryCodeKey, *countryCode);
        }
    }

    OptionalText accessToken = loadSecret(kKeychainAccessTokenKey);
    auto refresh = readRefreshSecret(loadSecret(kKeychainRefreshTokenKey).value_or(""));
    if (accessToken.value_or("").empty() || !refresh) return std::nullopt;

    const auto expiry = details_->getTime(kTokenExpiryKey);
    return Session{.accessToken = *std::move(accessToken),
                   .refreshToken = std::move(refresh->token),
                   .expiry = expiry ? std::max(*expiry, now) : now,
                   .userId = details_->getString(kUserIdKey),
                   .username = details_->getString(kUsernameKey),
                   .email = details_->getString(kEmailKey),
                   .countryCode = std::move(countryCode),
                   .clientKind = refresh->clientKind};
}

bool SessionStore::save(const Session &session) const {
    if (session.refreshToken.empty() || !saveSecret(kKeychainRefreshTokenKey, refreshSecret(session.refreshToken, session.clientKind))) {
        logError(("AuthService: failed to store the refresh token in " + place_ + "; the stored session is unchanged").c_str());
        return false;
    }
    const bool accessSaved = saveSecret(kKeychainAccessTokenKey, session.accessToken);
    if (!accessSaved) {
        logError(("AuthService: failed to store the access token in " + place_ + "; the next launch refreshes first").c_str());
    }
    details_->setTime(kTokenExpiryKey, accessSaved ? session.expiry : kLongAgo);
    setString(kUserIdKey, session.userId);
    setString(kUsernameKey, session.username);
    // Only overwrite a stored email when the response actually carried one:
    // refresh responses omit the user object, and losing it would silently
    // demote the "Email" status-line mode to its username fallback.
    if (!session.email.value_or("").empty()) setString(kEmailKey, session.email);
    setString(kCountryCodeKey, session.countryCode);
    return true;
}

void SessionStore::clear() const {
    (void)secrets_->erase(std::string(kKeychainAccessTokenKey));
    (void)secrets_->erase(std::string(kKeychainRefreshTokenKey));
    for (const char *key : {kTokenExpiryKey, kUserIdKey, kUsernameKey, kEmailKey, kCountryCodeKey}) details_->erase(key);
}

JL_COMPONENT_END
