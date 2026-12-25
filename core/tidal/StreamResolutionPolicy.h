//
//  StreamResolutionPolicy.h
//
//  Pure quality-fallback policy for stream resolution: which errors and
//  playback-info shapes trigger a downgrade, and what to fail with when the
//  cascade is exhausted. The stream resolver owns the async plumbing and
//  applies these decisions.
//

#pragma once

#include "tidal/TidalConstants.h"
#include "tidal/TidalErrors.h"

JL_COMPONENT_BEGIN(tidal)

enum class ResolveAction {
    Accept,          // use this playback info
    RetryLower,      // retry at nextQuality
    Fail,            // fail with failureCode/failureMessage
    PropagateError,  // fail with the original error
};

struct ResolveDecision {
    ResolveAction action = ResolveAction::Accept;
    Quality nextQuality = Quality::Low;  // valid for RetryLower
    /// Reason code: for Fail it is the error to report; for RetryLower it is
    /// why the downgrade happened (StreamNotAvailable, DRMProtected,
    /// SubscriptionRequired) so the caller can log accordingly.
    ErrorCode failureCode = ErrorCode::Internal;
    std::string failureMessage;  // valid for Fail, never empty there
};

/// Quality cascade: HI_RES_LOSSLESS -> LOSSLESS -> HIGH -> LOW. Returns the
/// input quality when there is nothing lower.
Quality nextLowerQuality(Quality quality);

/// Decision after an API error at the given quality. Only subscription/
/// quality errors (403) downgrade; auth, network, rate-limit and server
/// errors fail at every quality level, so they propagate immediately.
ResolveDecision decideAfterError(ErrorCode error, Quality quality);

struct PlaybackShape {
    bool hasDirectUrl = false;
    std::int64_t dashSegmentCount = 0;
    std::string_view dashMediaTemplate;
    bool dashEnabled = false;  // the setting
    bool drmProtected = false;
    bool previewOnly = false;
    std::string_view previewReason;
};

/// Decision after parsing playback info at the given quality.
/// A response is playable with either a direct URL or a usable DASH
/// SegmentTemplate (only when DASH is enabled in prefs).
/// `previewOnly` short-circuits everything else: a ~30s sample is not a
/// quality problem, so the cascade must not paper over it by retrying lower.
ResolveDecision decideAfterPlayback(const PlaybackShape& playback, Quality quality);

JL_COMPONENT_END
