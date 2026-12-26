//
//  SessionStore.h
//
//  Where a session outlives the program: the tokens among the user's secrets,
//  the rest (expiry, user id, names, country) beside the settings. That keeps
//  reads of what isn't secret away from the secrets.
//

#pragma once

#include "common/Settings.h"
#include "tidal/Models.h"
#include "tidal/Session.h"

JL_COMPONENT_BEGIN(tidal)

// Keys of the DetailStore. The secrets are kKeychainAccessTokenKey and
// kKeychainRefreshTokenKey.
inline constexpr const char *kTokenExpiryKey = "com.foobar2000.tidal.token_expiry";
inline constexpr const char *kUserIdKey = "com.foobar2000.tidal.user_id";
inline constexpr const char *kUsernameKey = "com.foobar2000.tidal.username";
inline constexpr const char *kEmailKey = "com.foobar2000.tidal.email";
inline constexpr const char *kCountryCodeKey = "com.foobar2000.tidal.country_code";

/// A few values by their full keys; NSUserDefaults on the Mac. Any thread. A
/// value of another type counts as missing.
struct DetailStore {
    virtual ~DetailStore() = default;
    virtual OptionalText getString(const std::string &key) = 0;
    virtual void setString(const std::string &key, const std::string &value) = 0;
    virtual std::optional<WallTime> getTime(const std::string &key) = 0;
    virtual void setTime(const std::string &key, WallTime value) = 0;
    virtual void erase(const std::string &key) = 0;
};

struct RefreshToken {
    std::string token;
    ClientKind clientKind = ClientKind::DeviceCode;
};

/// The refresh token together with the client that issued it, as one secret:
/// {"kind":"pkce"|"device","rt":token}.
std::string refreshSecret(std::string_view token, ClientKind kind);

/// The inverse. What is no such JSON object is a plain token from before the
/// browser sign-in, issued by the device-code client. Missing for "" and for
/// JSON without a usable "rt".
std::optional<RefreshToken> readRefreshSecret(std::string_view secret);

/// Any thread.
class SessionStore {
public:
    /// `place` is what logs call the secrets' place: "the Keychain".
    SessionStore(std::shared_ptr<SecretStore> secrets, std::shared_ptr<DetailStore> details, std::string place);

    /// Missing unless both tokens are there. An expiry in the past or missing
    /// becomes `now`. Without a stored country it takes and stores the system's:
    /// older versions stored none.
    std::optional<Session> load(const std::function<OptionalText()> &systemCountry, WallTime now) const;

    /// False when the refresh token could not be written; nothing else is
    /// written then, so the stored session is the old one intact. The refresh
    /// token goes first because it is what a restart needs: if only the access
    /// token then fails, the stored expiry is set in the past so the next launch
    /// refreshes with the new refresh token instead of trusting an access token
    /// from the previous session.
    bool save(const Session &session) const;

    void eraseEmail() const { details_->erase(kEmailKey); }
    void eraseUsername() const { details_->erase(kUsernameKey); }

    /// Everything, for signing out.
    void clear() const;

private:
    bool saveSecret(std::string_view name, const std::string &secret) const;
    OptionalText loadSecret(std::string_view name) const;
    void setString(const char *key, const OptionalText &value) const;

    std::shared_ptr<SecretStore> secrets_;
    std::shared_ptr<DetailStore> details_;
    std::string place_;
};

JL_COMPONENT_END
