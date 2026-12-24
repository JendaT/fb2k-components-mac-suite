//
//  TidalConstants.h
//  foo_jl_tidal_mac
//
//  The constants of tidal/TidalConstants.h as Foundation types
//

#pragma once

#import <Foundation/Foundation.h>
#import "../Core/TidalBridge.h"
#include "tidal/TidalConstants.h"

NS_ASSUME_NONNULL_BEGIN

#pragma mark - API Endpoints

static NSString * const kTidalAuthBaseURL = tidal::ns(jl::tidal::kAuthBaseUrl);
static NSString * const kTidalDeviceAuthEndpoint = tidal::ns(jl::tidal::kDeviceAuthPath);
static NSString * const kTidalTokenEndpoint = tidal::ns(jl::tidal::kTokenPath);
static NSString * const kTidalAPIBaseURL = tidal::ns(jl::tidal::kApiBaseUrl);
static NSString * const kTidalAPIv2BaseURL = tidal::ns(jl::tidal::kApiV2BaseUrl);
static NSString * const kTidalOpenAPIBaseURL = tidal::ns(jl::tidal::kOpenApiBaseUrl);
// Formats that take the track's id
static NSString * const kTidalTrackMetadataEndpoint = tidal::ns(std::string(jl::tidal::kTracksPath) + "%@");
static NSString * const kTidalPlaybackInfoEndpoint =
    tidal::ns(std::string(jl::tidal::kTracksPath) + "%@" + std::string(jl::tidal::kPlaybackInfoSuffix));
static NSString * const kTidalTrackRadioEndpoint =
    tidal::ns(std::string(jl::tidal::kTracksPath) + "%@" + std::string(jl::tidal::kRadioSuffix));

#pragma mark - OAuth Client Configuration

static NSString * const kTidalOAuthScopes = tidal::ns(jl::tidal::kOAuthScopes);
static NSString * const kTidalClientID = tidal::ns(jl::tidal::kClientId);
static NSString * const kTidalClientSecret = tidal::ns(jl::tidal::kClientSecret);
static NSString * const kTidalPKCEClientID = tidal::ns(jl::tidal::kPkceClientId);
static NSString * const kTidalPKCERedirectURI = tidal::ns(jl::tidal::kPkceRedirectUri);
static NSString * const kTidalPKCEAuthorizeURL = tidal::ns(jl::tidal::kPkceAuthorizeUrl);
static NSString * const kTidalPKCEScopes = tidal::ns(jl::tidal::kPkceScopes);

/// Which OAuth client issued a session's tokens. A refresh must use the
/// client that issued the refresh token.
typedef NS_ENUM(NSInteger, JLTidalClientKind) {
    JLTidalClientKindDeviceCode = (NSInteger)jl::tidal::ClientKind::DeviceCode,
    JLTidalClientKindPKCE = (NSInteger)jl::tidal::ClientKind::Pkce,
};

static inline NSString * JLTidalClientIDForKind(JLTidalClientKind kind) {
    return tidal::ns(jl::tidal::clientId(static_cast<jl::tidal::ClientKind>(kind)));
}

static inline NSString * JLTidalClientSecretForKind(JLTidalClientKind kind) {
    return tidal::ns(jl::tidal::clientSecret(static_cast<jl::tidal::ClientKind>(kind)));
}

/// Log name of a client kind ("TIDAL session: browser (PKCE)").
static inline NSString * JLTidalClientKindLogName(JLTidalClientKind kind) {
    return tidal::ns(jl::tidal::clientLogName(static_cast<jl::tidal::ClientKind>(kind)));
}

#pragma mark - Protocol Constants

// URL scheme for tidal:// protocol
static NSString * const kTidalURLScheme = @"tidal";

// Metadata field names
static NSString * const kTidalMetadataQuality = tidal::ns(jl::tidal::kMetadataQuality);
static NSString * const kTidalMetadataTrackID = tidal::ns(jl::tidal::kMetadataTrackId);

#pragma mark - Audio Quality Tiers

typedef NS_ENUM(NSInteger, JLTidalQuality) {
    JLTidalQualityLow = (NSInteger)jl::tidal::Quality::Low,
    JLTidalQualityHigh = (NSInteger)jl::tidal::Quality::High,
    JLTidalQualityLossless = (NSInteger)jl::tidal::Quality::Lossless,
    JLTidalQualityHiRes = (NSInteger)jl::tidal::Quality::HiRes,
    JLTidalQualityHiResLossless = (NSInteger)jl::tidal::Quality::HiResLossless,
};

static inline jl::tidal::Quality JLTidalCoreQuality(JLTidalQuality quality) {
    return static_cast<jl::tidal::Quality>(quality);
}

static inline JLTidalQuality JLTidalQualityFromCore(jl::tidal::Quality quality) {
    return static_cast<JLTidalQuality>(quality);
}

// String representations for API requests
static inline NSString * JLTidalQualityToString(JLTidalQuality quality) {
    return tidal::ns(jl::tidal::qualityName(JLTidalCoreQuality(quality)));
}

// Reverse of JLTidalQualityToString. Returns NO for anything that is not one
// of the five exact tokens.
static inline BOOL JLTidalQualityFromString(NSString * _Nullable token,
                                            JLTidalQuality *outQuality) {
    if (!token || !outQuality) return NO;
    const auto quality = jl::tidal::qualityFromName(tidal::str(token));
    if (!quality) return NO;
    *outQuality = JLTidalQualityFromCore(*quality);
    return YES;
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

static const NSTimeInterval kTidalDeviceCodePollInterval = jl::tidal::kDeviceCodePollInterval;

// Device code expiration (seconds) - typically 300s from API
static const NSTimeInterval kTidalDeviceCodeDefaultExpiry = 300.0;

static const NSTimeInterval kTidalStreamCacheTTL = jl::tidal::kStreamCacheTtl;
static const NSTimeInterval kTidalTokenRefreshBuffer = jl::tidal::kTokenRefreshBuffer;

#pragma mark - Rate Limiting

static const NSTimeInterval kTidalRateLimitInitialBackoff = jl::tidal::kRateLimitInitialBackoff;
static const NSTimeInterval kTidalRateLimitMaxBackoff = jl::tidal::kRateLimitMaxBackoff;
static const double kTidalRateLimitBackoffMultiplier = jl::tidal::kRateLimitBackoffMultiplier;

#pragma mark - Keychain Configuration

static NSString * const kTidalKeychainService = tidal::ns(jl::tidal::kKeychainService);
static NSString * const kTidalKeychainAccessTokenKey = tidal::ns(jl::tidal::kKeychainAccessTokenKey);
static NSString * const kTidalKeychainRefreshTokenKey = tidal::ns(jl::tidal::kKeychainRefreshTokenKey);

NS_ASSUME_NONNULL_END
