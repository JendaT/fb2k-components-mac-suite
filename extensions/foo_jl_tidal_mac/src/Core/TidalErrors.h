//
//  TidalErrors.h
//  foo_jl_tidal_mac
//
//  Error types and domain for Tidal integration
//

#pragma once

#import <Foundation/Foundation.h>
#import "../../../../shared/mac/Bridge.h"
#include "tidal/TidalErrors.h"

NS_ASSUME_NONNULL_BEGIN

// Error domain for all Tidal-related errors
extern NSString * const JLTidalErrorDomain;

// Error codes for Tidal operations
typedef NS_ENUM(NSInteger, JLTidalErrorCode) {
    // Authentication errors (1xx)
    JLTidalErrorNotAuthenticated = (NSInteger)jl::tidal::ErrorCode::NotAuthenticated,
    JLTidalErrorDeviceCodeExpired = (NSInteger)jl::tidal::ErrorCode::DeviceCodeExpired,
    JLTidalErrorDeviceCodePending = (NSInteger)jl::tidal::ErrorCode::DeviceCodePending,
    JLTidalErrorAuthorizationDenied = (NSInteger)jl::tidal::ErrorCode::AuthorizationDenied,
    JLTidalErrorTokenRefreshFailed = (NSInteger)jl::tidal::ErrorCode::TokenRefreshFailed,
    JLTidalErrorInvalidGrant = (NSInteger)jl::tidal::ErrorCode::InvalidGrant,

    // API errors (2xx)
    JLTidalErrorNetworkFailure = (NSInteger)jl::tidal::ErrorCode::NetworkFailure,
    JLTidalErrorInvalidResponse = (NSInteger)jl::tidal::ErrorCode::InvalidResponse,
    JLTidalErrorRateLimited = (NSInteger)jl::tidal::ErrorCode::RateLimited,
    JLTidalErrorServerError = (NSInteger)jl::tidal::ErrorCode::ServerError,
    JLTidalErrorTrackNotFound = (NSInteger)jl::tidal::ErrorCode::TrackNotFound,
    JLTidalErrorSubscriptionRequired = (NSInteger)jl::tidal::ErrorCode::SubscriptionRequired,
    JLTidalErrorAccessDenied = (NSInteger)jl::tidal::ErrorCode::AccessDenied,       // 403 that is NOT a subscription problem
    JLTidalErrorNoRadio = (NSInteger)jl::tidal::ErrorCode::NoRadio,            // the track has no radio

    // Stream errors (3xx)
    JLTidalErrorStreamNotAvailable = (NSInteger)jl::tidal::ErrorCode::StreamNotAvailable,
    JLTidalErrorDRMProtected = (NSInteger)jl::tidal::ErrorCode::DRMProtected,
    JLTidalErrorStreamExpired = (NSInteger)jl::tidal::ErrorCode::StreamExpired,
    JLTidalErrorQualityNotAvailable = (NSInteger)jl::tidal::ErrorCode::QualityNotAvailable,
    JLTidalErrorManifestParseFailed = (NSInteger)jl::tidal::ErrorCode::ManifestParseFailed,
    JLTidalErrorPreviewOnly = (NSInteger)jl::tidal::ErrorCode::PreviewOnly,

    // URL errors (4xx)
    JLTidalErrorInvalidURL = (NSInteger)jl::tidal::ErrorCode::InvalidURL,
    JLTidalErrorUnsupportedURLType = (NSInteger)jl::tidal::ErrorCode::UnsupportedURLType,

    // Keychain errors (5xx)
    JLTidalErrorKeychainAccess = (NSInteger)jl::tidal::ErrorCode::KeychainAccess,
    JLTidalErrorKeychainStore = (NSInteger)jl::tidal::ErrorCode::KeychainStore,
    JLTidalErrorKeychainDelete = (NSInteger)jl::tidal::ErrorCode::KeychainDelete,

    // Internal errors (9xx)
    JLTidalErrorInternal = (NSInteger)jl::tidal::ErrorCode::Internal,
    JLTidalErrorCancelled = (NSInteger)jl::tidal::ErrorCode::Cancelled
};

// Helper to create NSError with Tidal domain
static inline NSError *JLTidalError(JLTidalErrorCode code, NSString * _Nullable message) {
    NSDictionary *userInfo = nil;
    if (message) {
        userInfo = @{NSLocalizedDescriptionKey: message};
    }
    return [NSError errorWithDomain:JLTidalErrorDomain code:code userInfo:userInfo];
}

// The core's failure. That of a transport keeps the transport's code under
// NSUnderlyingErrorKey, so a reader can tell a timeout from no network.
static inline NSError *JLTidalErrorFrom(const jl::tidal::Failure &failure) {
    NSMutableDictionary *userInfo = [@{NSLocalizedDescriptionKey: jl::ns(failure.message)} mutableCopy];
    if (failure.transportCode != 0) {
        userInfo[NSUnderlyingErrorKey] = [NSError errorWithDomain:NSURLErrorDomain code:failure.transportCode userInfo:nil];
    }
    const auto code = failure.code.value_or(jl::tidal::ErrorCode::Internal);
    return [NSError errorWithDomain:JLTidalErrorDomain code:(NSInteger)code userInfo:userInfo];
}

// An error for the core; nothing for nil.
static inline std::optional<jl::tidal::Failure> JLTidalFailure(NSError * _Nullable error) {
    if (!error) return std::nullopt;
    jl::tidal::Failure failure{.message = jl::str(error.localizedDescription)};
    if ([error.domain isEqualToString:JLTidalErrorDomain]) failure.code = static_cast<jl::tidal::ErrorCode>(error.code);
    NSError *underlying = error.userInfo[NSUnderlyingErrorKey];
    if ([underlying isKindOfClass:[NSError class]] && [underlying.domain isEqualToString:NSURLErrorDomain]) {
        failure.transportCode = (int)underlying.code;
        failure.timedOut = underlying.code == NSURLErrorTimedOut;
    }
    return failure;
}

// Looks at the code alone, whatever the domain is.
static inline BOOL JLTidalErrorIsTerminalAuthFailure(NSError *error) {
    return jl::tidal::isTerminalAuthFailure(static_cast<jl::tidal::ErrorCode>(error.code));
}

static inline BOOL JLTidalErrorIsRetryable(NSError *error) {
    return [error.domain isEqualToString:JLTidalErrorDomain] &&
           jl::tidal::isRetryable(static_cast<jl::tidal::ErrorCode>(error.code));
}

// Helper to check if error requires re-authentication
static inline BOOL JLTidalErrorRequiresReauth(NSError *error) {
    if (![error.domain isEqualToString:JLTidalErrorDomain]) {
        return NO;
    }

    switch ((JLTidalErrorCode)error.code) {
        case JLTidalErrorNotAuthenticated:
        case JLTidalErrorTokenRefreshFailed:
        case JLTidalErrorInvalidGrant:
            return YES;
        default:
            return NO;
    }
}

NS_ASSUME_NONNULL_END
