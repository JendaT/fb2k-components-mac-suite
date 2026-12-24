//
//  TidalConstants.h
//  foo_jl_tidal_mac
//
//  API endpoints, client credentials, and protocol constants
//

#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

#pragma mark - API Endpoints

// OAuth 2.0 Device Authorization endpoints
static NSString * const kTidalAuthBaseURL = @"https://auth.tidal.com";
static NSString * const kTidalDeviceAuthEndpoint = @"/v1/oauth2/device_authorization";
static NSString * const kTidalTokenEndpoint = @"/v1/oauth2/token";

// Main API endpoints
static NSString * const kTidalAPIBaseURL = @"https://api.tidal.com";
// Not listen.tidal.com: it answers with a 301 to tidal.com, and NSURLSession
// drops the Authorization header on that cross-host redirect, so every v2
// request arrived without a token (400 "Token is missing").
static NSString * const kTidalAPIv2BaseURL = @"https://api.tidal.com/v2";
// Official public API. Used for the ISRC filter, which the v1 surface has no
// equivalent for (free-text search over a relevance ranking is not a lookup).
static NSString * const kTidalOpenAPIBaseURL = @"https://openapi.tidal.com/v2";
static NSString * const kTidalPlaybackInfoEndpoint = @"/v1/tracks/%@/playbackinfopostpaywall";
static NSString * const kTidalTrackMetadataEndpoint = @"/v1/tracks/%@";
static NSString * const kTidalTrackRadioEndpoint = @"/v1/tracks/%@/radio";

// CDN endpoints (returned dynamically in playback info)
// These are just for reference - actual URLs come from API responses

#pragma mark - OAuth Client Configuration

// Client credentials for Device Authorization Grant
// Used by python-tidal and other open source projects.
// TIDAL serves this client ("Android Automotive HiRes") AAC 320 at most,
// whatever the subscription (docs/research/2026-11-19-quality-capped-device-client.md).
static NSString * const kTidalClientID = @"fX2JxdmntZWK0ixT";
static NSString * const kTidalClientSecret = @"1Nn9AfDAjxrgJFJbKNWLeAyKGVGmINuXPPLHVXAvxAg=";

// OAuth scopes
static NSString * const kTidalOAuthScopes = @"r_usr w_usr w_sub";

// Client credentials for the browser sign-in (Authorization Code + PKCE).
// The Android app's client, as used by python-tidal's login_pkce; it is the
// one that gets LOSSLESS and HI_RES_LOSSLESS. Verified against python-tidal
// main tidalapi/session.py, 2026-11-19. Same accepted-risk policy as the
// device-code pair above.
static NSString * const kTidalPKCEClientID = @"6BDSRdpK9hqEBTgU";
static NSString * const kTidalPKCEClientSecret = @"xeuPmY7nbpZ9IIbLAcQ93shka1VNheUAqN6IcszjTG8=";
static NSString * const kTidalPKCERedirectURI = @"https://tidal.com/android/login/auth";
static NSString * const kTidalPKCEAuthorizeURL = @"https://login.tidal.com/authorize";
// Sent verbatim, plus signs included, as python-tidal does (its form encoder
// turns them into %2B, and so does JLTidalFormEncode).
static NSString * const kTidalPKCEScopes = @"r_usr+w_usr+w_sub";

/// Which OAuth client issued a session's tokens. A refresh must use the
/// client that issued the refresh token.
typedef NS_ENUM(NSInteger, JLTidalClientKind) {
    JLTidalClientKindDeviceCode = 0,
    JLTidalClientKindPKCE = 1,
};

static inline NSString * JLTidalClientIDForKind(JLTidalClientKind kind) {
    return kind == JLTidalClientKindPKCE ? kTidalPKCEClientID : kTidalClientID;
}

static inline NSString * JLTidalClientSecretForKind(JLTidalClientKind kind) {
    return kind == JLTidalClientKindPKCE ? kTidalPKCEClientSecret : kTidalClientSecret;
}

/// Log name of a client kind ("TIDAL session: browser (PKCE)").
static inline NSString * JLTidalClientKindLogName(JLTidalClientKind kind) {
    return kind == JLTidalClientKindPKCE ? @"browser (PKCE)" : @"device code";
}

#pragma mark - Protocol Constants

// URL scheme for tidal:// protocol
static NSString * const kTidalURLScheme = @"tidal";

// Metadata field names
static NSString * const kTidalMetadataQuality = @"TIDAL_QUALITY";
static NSString * const kTidalMetadataTrackID = @"TIDAL_TRACK_ID";

#pragma mark - Audio Quality Tiers

typedef NS_ENUM(NSInteger, JLTidalQuality) {
    JLTidalQualityLow = 0,           // AAC 96kbps
    JLTidalQualityHigh = 1,          // AAC 320kbps
    JLTidalQualityLossless = 2,      // FLAC 16/44.1
    JLTidalQualityHiRes = 3,         // FLAC 24/96 (MQA)
    JLTidalQualityHiResLossless = 4  // FLAC 24/192
};

// String representations for API requests
static inline NSString * JLTidalQualityToString(JLTidalQuality quality) {
    switch (quality) {
        case JLTidalQualityLow: return @"LOW";
        case JLTidalQualityHigh: return @"HIGH";
        case JLTidalQualityLossless: return @"LOSSLESS";
        case JLTidalQualityHiRes: return @"HI_RES";
        case JLTidalQualityHiResLossless: return @"HI_RES_LOSSLESS";
    }
}

// Reverse of JLTidalQualityToString. Returns NO for anything that is not one
// of the five exact tokens, so untrusted input (a "q=" parameter carried by a
// playlist entry) cannot smuggle an arbitrary value into an API request.
static inline BOOL JLTidalQualityFromString(NSString * _Nullable token,
                                            JLTidalQuality *outQuality) {
    if (!token || !outQuality) return NO;
    static NSString * const names[] = {@"LOW", @"HIGH", @"LOSSLESS", @"HI_RES", @"HI_RES_LOSSLESS"};
    static const JLTidalQuality values[] = {JLTidalQualityLow, JLTidalQualityHigh,
                                            JLTidalQualityLossless, JLTidalQualityHiRes,
                                            JLTidalQualityHiResLossless};
    for (NSUInteger i = 0; i < 5; i++) {
        if ([token isEqualToString:names[i]]) {
            *outQuality = values[i];
            return YES;
        }
    }
    return NO;
}

// Quality fallback order (highest to lowest)
static const JLTidalQuality kTidalQualityFallbackOrder[] = {
    JLTidalQualityHiResLossless,
    JLTidalQualityHiRes,
    JLTidalQualityLossless,
    JLTidalQualityHigh,
    JLTidalQualityLow
};
static const NSInteger kTidalQualityFallbackCount = 5;

#pragma mark - Timing Constants

// Device code polling interval (seconds) - per RFC 8628
static const NSTimeInterval kTidalDeviceCodePollInterval = 5.0;

// Device code expiration (seconds) - typically 300s from API
static const NSTimeInterval kTidalDeviceCodeDefaultExpiry = 300.0;

// Stream URL cache TTL (seconds) - conservative for signed URLs
static const NSTimeInterval kTidalStreamCacheTTL = 900.0;  // 15 minutes

// Token refresh buffer (seconds) - refresh before actual expiry
static const NSTimeInterval kTidalTokenRefreshBuffer = 300.0;  // 5 minutes

#pragma mark - Rate Limiting

// Initial backoff for 429 responses (seconds)
static const NSTimeInterval kTidalRateLimitInitialBackoff = 1.0;

// Maximum backoff (seconds)
static const NSTimeInterval kTidalRateLimitMaxBackoff = 60.0;

// Backoff multiplier
static const double kTidalRateLimitBackoffMultiplier = 2.0;

#pragma mark - Keychain Configuration

static NSString * const kTidalKeychainService = @"com.foobar2000.tidal";
static NSString * const kTidalKeychainAccessTokenKey = @"access_token";
static NSString * const kTidalKeychainRefreshTokenKey = @"refresh_token";

NS_ASSUME_NONNULL_END
