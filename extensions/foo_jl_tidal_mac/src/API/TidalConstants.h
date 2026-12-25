//
//  TidalConstants.h
//  foo_jl_tidal_mac
//
//  The constants of tidal/TidalConstants.h as Foundation types
//

#pragma once

#import <Foundation/Foundation.h>
#import "../../../../shared/mac/Bridge.h"
#include "../Core/TidalNamespace.h"
#include "tidal/TidalConstants.h"

NS_ASSUME_NONNULL_BEGIN

#pragma mark - API Endpoints

static NSString * const kTidalAuthBaseURL = jl::ns(jl::tidal::kAuthBaseUrl);
static NSString * const kTidalDeviceAuthEndpoint = jl::ns(jl::tidal::kDeviceAuthPath);
static NSString * const kTidalTokenEndpoint = jl::ns(jl::tidal::kTokenPath);
static NSString * const kTidalAPIBaseURL = jl::ns(jl::tidal::kApiBaseUrl);
static NSString * const kTidalAPIv2BaseURL = jl::ns(jl::tidal::kApiV2BaseUrl);
static NSString * const kTidalOpenAPIBaseURL = jl::ns(jl::tidal::kOpenApiBaseUrl);
// Formats that take the track's id
static NSString * const kTidalTrackMetadataEndpoint = jl::ns(std::string(jl::tidal::kTracksPath) + "%@");
static NSString * const kTidalPlaybackInfoEndpoint =
    jl::ns(std::string(jl::tidal::kTracksPath) + "%@" + std::string(jl::tidal::kPlaybackInfoSuffix));
static NSString * const kTidalTrackRadioEndpoint =
    jl::ns(std::string(jl::tidal::kTracksPath) + "%@" + std::string(jl::tidal::kRadioSuffix));

#pragma mark - OAuth Client Configuration

/// Which OAuth client issued a session's tokens. A refresh must use the
/// client that issued the refresh token.
typedef NS_ENUM(NSInteger, JLTidalClientKind) {
    JLTidalClientKindDeviceCode = (NSInteger)jl::tidal::ClientKind::DeviceCode,
    JLTidalClientKindPKCE = (NSInteger)jl::tidal::ClientKind::Pkce,
};

/// Log name of a client kind ("TIDAL session: browser (PKCE)").
static inline NSString * JLTidalClientKindLogName(JLTidalClientKind kind) {
    return jl::ns(jl::tidal::clientLogName(static_cast<jl::tidal::ClientKind>(kind)));
}

#pragma mark - Protocol Constants

// Metadata field names
static NSString * const kTidalMetadataQuality = jl::ns(jl::tidal::kMetadataQuality);
static NSString * const kTidalMetadataTrackID = jl::ns(jl::tidal::kMetadataTrackId);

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
    return jl::ns(jl::tidal::qualityName(JLTidalCoreQuality(quality)));
}

// Reverse of JLTidalQualityToString. Returns NO for anything that is not one
// of the five exact tokens.
static inline BOOL JLTidalQualityFromString(NSString * _Nullable token,
                                            JLTidalQuality *outQuality) {
    if (!token || !outQuality) return NO;
    const auto quality = jl::tidal::qualityFromName(jl::str(token));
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

static NSString * const kTidalKeychainService = jl::ns(jl::tidal::kKeychainService);
static NSString * const kTidalKeychainAccessTokenKey = jl::ns(jl::tidal::kKeychainAccessTokenKey);
static NSString * const kTidalKeychainRefreshTokenKey = jl::ns(jl::tidal::kKeychainRefreshTokenKey);

NS_ASSUME_NONNULL_END
