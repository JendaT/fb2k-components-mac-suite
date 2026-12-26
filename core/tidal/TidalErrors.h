//
//  TidalErrors.h
//
//  Error codes of the component
//

#pragma once

#include "common/Base.h"

JL_COMPONENT_BEGIN(tidal)

enum class ErrorCode : std::int64_t {
    // Authentication errors (1xx)
    NotAuthenticated = 100,
    DeviceCodeExpired = 101,
    DeviceCodePending = 102,
    AuthorizationDenied = 103,
    TokenRefreshFailed = 104,
    InvalidGrant = 105,

    // API errors (2xx)
    NetworkFailure = 200,
    InvalidResponse = 201,
    RateLimited = 202,
    ServerError = 203,
    TrackNotFound = 204,
    SubscriptionRequired = 205,
    AccessDenied = 206,       // 403 that is NOT a subscription problem
    NoRadio = 207,            // the track has no radio

    // Stream errors (3xx)
    StreamNotAvailable = 300,
    DRMProtected = 301,
    StreamExpired = 302,
    QualityNotAvailable = 303,
    ManifestParseFailed = 304,
    PreviewOnly = 305,

    // URL errors (4xx)
    InvalidURL = 400,
    UnsupportedURLType = 401,

    // Keychain errors (5xx)
    KeychainAccess = 500,
    KeychainStore = 501,
    KeychainDelete = 502,

    // Internal errors (9xx)
    Internal = 900,
    Cancelled = 901
};

/// An error as the core sees it.
struct Failure {
    std::optional<ErrorCode> code;  // missing for an error that isn't the component's
    std::string message;
    bool timedOut = false;          // a NetworkFailure whose request timed out
    int transportCode = 0;          // the system's number for a NetworkFailure, 0 if it gave none
};

/// A refresh failure the refresh token cannot recover from: the grant itself
/// was rejected, so retrying posts the same dead token forever and only a new
/// device pairing helps. Everything else (offline, 5xx, 429) is transient and
/// must NOT cost the user their stored session.
///
/// The terminal set is the five codes TIDAL's own Auth.md names as logout
/// triggers; anything unrecognised is treated as transient, because wrongly
/// keeping a dead token costs a retry while wrongly wiping a live one costs a
/// full re-pairing.
constexpr bool isTerminalAuthFailure(ErrorCode code) {
    return code == ErrorCode::InvalidGrant || code == ErrorCode::AuthorizationDenied;
}

constexpr bool isRetryable(ErrorCode code) {
    return code == ErrorCode::NetworkFailure || code == ErrorCode::RateLimited || code == ErrorCode::ServerError ||
           code == ErrorCode::StreamExpired;
}

JL_COMPONENT_END
