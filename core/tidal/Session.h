//
//  Session.h
//
//  OAuth token container for Tidal authentication
//

#pragma once

#include "common/DateTime.h"
#include "tidal/TidalConstants.h"

JL_COMPONENT_BEGIN(tidal)

struct Session {
    std::string accessToken;   // for API requests
    std::string refreshToken;  // for obtaining new access tokens
    WallTime expiry;
    std::optional<std::string> userId;

    /// For accounts created with an email address Tidal commonly reports the
    /// email here, so this may equal `email`.
    std::optional<std::string> username;
    std::optional<std::string> email;
    std::optional<std::string> countryCode;  // for content availability

    /// OAuth client that issued the tokens. Refresh must use the same client.
    ClientKind clientKind = ClientKind::DeviceCode;

    bool isExpired(WallTime now) const { return expiry <= now; }

    /// Includes the buffer time before the expiry.
    bool needsRefresh(WallTime now) const;

    /// Has an access token that isn't expired.
    bool isValid(WallTime now) const { return !accessToken.empty() && !isExpired(now); }

    /// A copy with a new access token.
    Session withAccessToken(std::string token, double expiresIn, WallTime now) const;

    /// A copy with userId and countryCode filled in where this session has none
    /// (the PKCE exchange falls back to GET /v1/sessions for them). The expiry
    /// stays the same instant.
    Session filled(const std::optional<std::string> &newUserId, const std::optional<std::string> &newCountryCode) const;
};

/// `seconds` from now, as OAuth answers give it.
WallTime expiryAfter(double seconds, WallTime now);

JL_COMPONENT_END
