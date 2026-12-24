//
//  TidalConstants.h
//
//  API endpoints, client credentials, and protocol constants
//

#pragma once

#include "common/Base.h"

JL_COMPONENT_BEGIN(tidal)

// OAuth 2.0 Device Authorization endpoints
inline constexpr std::string_view kAuthBaseUrl = "https://auth.tidal.com";
inline constexpr std::string_view kDeviceAuthPath = "/v1/oauth2/device_authorization";
inline constexpr std::string_view kTokenPath = "/v1/oauth2/token";

// Main API endpoints
inline constexpr std::string_view kApiBaseUrl = "https://api.tidal.com";
// Not listen.tidal.com: it answers with a 301 to tidal.com, and NSURLSession
// drops the Authorization header on that cross-host redirect, so every v2
// request arrived without a token (400 "Token is missing").
inline constexpr std::string_view kApiV2BaseUrl = "https://api.tidal.com/v2";
// Official public API. Used for the ISRC filter, which the v1 surface has no
// equivalent for (free-text search over a relevance ranking is not a lookup).
inline constexpr std::string_view kOpenApiBaseUrl = "https://openapi.tidal.com/v2";
// A track is kTracksPath and its id, followed by nothing or one of these.
inline constexpr std::string_view kTracksPath = "/v1/tracks/";
inline constexpr std::string_view kPlaybackInfoSuffix = "/playbackinfopostpaywall";
inline constexpr std::string_view kRadioSuffix = "/radio";

// Client credentials for Device Authorization Grant
// Used by python-tidal and other open source projects.
// TIDAL serves this client ("Android Automotive HiRes") AAC 320 at most,
// whatever the subscription (docs/research/2026-11-19-quality-capped-device-client.md
// of the Mac component).
inline constexpr std::string_view kClientId = "fX2JxdmntZWK0ixT";
inline constexpr std::string_view kClientSecret = "1Nn9AfDAjxrgJFJbKNWLeAyKGVGmINuXPPLHVXAvxAg=";
inline constexpr std::string_view kOAuthScopes = "r_usr w_usr w_sub";

// Client credentials for the browser sign-in (Authorization Code + PKCE).
// The Android app's client, as used by python-tidal's login_pkce; it is the
// one that gets LOSSLESS and HI_RES_LOSSLESS. Verified against python-tidal
// main tidalapi/session.py, 2026-11-19. Same accepted-risk policy as the
// device-code pair above.
inline constexpr std::string_view kPkceClientId = "6BDSRdpK9hqEBTgU";
inline constexpr std::string_view kPkceClientSecret = "xeuPmY7nbpZ9IIbLAcQ93shka1VNheUAqN6IcszjTG8=";
inline constexpr std::string_view kPkceRedirectUri = "https://tidal.com/android/login/auth";
inline constexpr std::string_view kPkceAuthorizeUrl = "https://login.tidal.com/authorize";
// Sent verbatim, plus signs included, as python-tidal does (its form encoder
// turns them into %2B, and so does the component's).
inline constexpr std::string_view kPkceScopes = "r_usr+w_usr+w_sub";

/// Which OAuth client issued a session's tokens. A refresh must use the
/// client that issued the refresh token.
enum class ClientKind : int { DeviceCode = 0, Pkce = 1 };

constexpr std::string_view clientId(ClientKind kind) { return kind == ClientKind::Pkce ? kPkceClientId : kClientId; }
constexpr std::string_view clientSecret(ClientKind kind) {
    return kind == ClientKind::Pkce ? kPkceClientSecret : kClientSecret;
}
/// Log name of a client kind ("TIDAL session: browser (PKCE)").
constexpr std::string_view clientLogName(ClientKind kind) {
    return kind == ClientKind::Pkce ? "browser (PKCE)" : "device code";
}

// Metadata field names
inline constexpr std::string_view kMetadataQuality = "TIDAL_QUALITY";
inline constexpr std::string_view kMetadataTrackId = "TIDAL_TRACK_ID";

/// The numbers are stored in the settings.
enum class Quality : int {
    Low = 0,           // AAC 96kbps
    High = 1,          // AAC 320kbps
    Lossless = 2,      // FLAC 16/44.1
    HiRes = 3,         // FLAC 24/96 (MQA)
    HiResLossless = 4  // FLAC 24/192
};

/// The name in API requests and in a "q=" parameter. Empty for a number that is no quality.
std::string_view qualityName(Quality quality);

/// Nothing for anything that is not one of the five exact names, so untrusted
/// input (a "q=" parameter carried by a playlist entry) cannot smuggle an
/// arbitrary value into an API request.
std::optional<Quality> qualityFromName(std::string_view name);

// Seconds. The device code interval is RFC 8628's.
inline constexpr double kDeviceCodePollInterval = 5.0;
inline constexpr double kStreamCacheTtl = 900.0;      // conservative for signed URLs
inline constexpr double kTokenRefreshBuffer = 300.0;  // refresh before actual expiry

// Waits after 429 responses (seconds)
inline constexpr double kRateLimitInitialBackoff = 1.0;
inline constexpr double kRateLimitMaxBackoff = 60.0;
inline constexpr double kRateLimitBackoffMultiplier = 2.0;

// Where the Mac keeps the tokens
inline constexpr std::string_view kKeychainService = "com.foobar2000.tidal";
inline constexpr std::string_view kKeychainAccessTokenKey = "access_token";
inline constexpr std::string_view kKeychainRefreshTokenKey = "refresh_token";

JL_COMPONENT_END
