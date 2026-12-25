//
//  StreamResolutionPolicyTests.cpp
//
//  Unit tests for the quality-fallback policy: cascade order, which errors
//  downgrade, DASH acceptance gating, and DRM handling.
//

#include "tidal/StreamResolutionPolicy.h"
#include "common/tests/Check.h"

using namespace jl::tidal;

TEST(qualityCascade) {
    // HI_RES (MQA) is skipped on the way down: TIDAL retired MQA on
    // 2024-07-24, so a request for it can only answer with something else.
    CHECK(nextLowerQuality(Quality::HiResLossless) == Quality::Lossless);  // HiResLossless skips the retired MQA tier
    // a response that still says HiRes still steps down to Lossless
    CHECK(nextLowerQuality(Quality::HiRes) == Quality::Lossless);
    CHECK(nextLowerQuality(Quality::Lossless) == Quality::High);  // Lossless -> High
    CHECK(nextLowerQuality(Quality::High) == Quality::Low);  // High -> Low
    CHECK(nextLowerQuality(Quality::Low) == Quality::Low);  // Low is the floor
}

TEST(errorDecisions) {
    const ErrorCode subscription = ErrorCode::SubscriptionRequired;
    const ErrorCode network = ErrorCode::NetworkFailure;
    const ErrorCode auth = ErrorCode::NotAuthenticated;

    // 403 downgrades while a lower quality exists
    ResolveDecision d = decideAfterError(subscription, Quality::HiRes);
    CHECK(d.action == ResolveAction::RetryLower);  // 403 at HiRes retries lower
    CHECK(d.nextQuality == Quality::Lossless);  // 403 at HiRes -> Lossless

    // 403 at the floor propagates the original error
    d = decideAfterError(subscription, Quality::Low);
    CHECK(d.action == ResolveAction::PropagateError);  // 403 at Low propagates

    // Network/auth errors never downgrade
    d = decideAfterError(network, Quality::HiResLossless);
    CHECK(d.action == ResolveAction::PropagateError);  // network error propagates
    d = decideAfterError(auth, Quality::HiResLossless);
    CHECK(d.action == ResolveAction::PropagateError);  // auth error propagates
}

TEST(playbackDecisions) {
    // Direct URL, no DRM -> accept
    ResolveDecision d = decideAfterPlayback({true, 0, {}, true, false, false, {}}, Quality::Lossless);
    CHECK(d.action == ResolveAction::Accept);  // direct URL accepted

    // No direct URL but usable DASH (enabled) -> accept
    d = decideAfterPlayback({false, 42, "https://cdn/s_$Number$.mp4", true, false, false, {}}, Quality::Lossless);
    CHECK(d.action == ResolveAction::Accept);  // DASH accepted when enabled

    // Same DASH manifest with the pref disabled -> downgrade
    d = decideAfterPlayback({false, 42, "https://cdn/s_$Number$.mp4", false, false, false, {}}, Quality::Lossless);
    CHECK(d.action == ResolveAction::RetryLower);  // DASH ignored when disabled
    CHECK(d.nextQuality == Quality::High);  // downgrades Lossless -> High
    CHECK(d.failureCode == ErrorCode::StreamNotAvailable);  // reason is stream-not-available

    // DASH with zero segments is not usable
    d = decideAfterPlayback({false, 0, "https://cdn/s_$Number$.mp4", true, false, false, {}}, Quality::High);
    CHECK(d.action == ResolveAction::RetryLower);  // zero segments -> retry

    // Nothing playable at the floor -> fail StreamNotAvailable
    d = decideAfterPlayback({false, 0, {}, true, false, false, {}}, Quality::Low);
    CHECK(d.action == ResolveAction::Fail);  // nothing playable at Low fails
    CHECK(d.failureCode == ErrorCode::StreamNotAvailable);  // fails stream-not-available
    CHECK(!d.failureMessage.empty());  // failure carries a message

    // DRM downgrades even when a direct URL exists
    d = decideAfterPlayback({true, 0, {}, true, true, false, {}}, Quality::Lossless);
    CHECK(d.action == ResolveAction::RetryLower);  // DRM retries lower
    CHECK(d.failureCode == ErrorCode::DRMProtected);  // reason is DRM

    // DRM at the floor -> fail DRMProtected
    d = decideAfterPlayback({true, 0, {}, true, true, false, {}}, Quality::Low);
    CHECK(d.action == ResolveAction::Fail);  // DRM at Low fails
    CHECK(d.failureCode == ErrorCode::DRMProtected);  // fails DRM-protected
}

// A preview is a well-formed 200 carrying ~30s of audio. It must not be
// mistaken for a tier problem: retrying lower fetches another sample.
TEST(previewAssetsRejected) {
    ResolveDecision d = decideAfterPlayback({true, 0, {}, true, false, true, "FULL_REQUIRES_SUBSCRIPTION"}, Quality::HiResLossless);
    CHECK(d.action == ResolveAction::Fail);  // preview fails instead of playing
    CHECK(d.failureCode == ErrorCode::PreviewOnly);  // reason is preview-only
    CHECK(!d.failureMessage.empty());  // carries a message
    // message carries the server's reason
    CHECK(d.failureMessage.find("FULL_REQUIRES_SUBSCRIPTION") != std::string::npos);

    // Not a quality problem: no downgrade even with tiers left below.
    d = decideAfterPlayback({false, 42, "https://cdn/s_$Number$.mp4", true, false, true, {}}, Quality::Lossless);
    CHECK(d.action == ResolveAction::Fail);  // preview never retries lower
    CHECK(!d.failureMessage.empty());  // message present without a server reason

    // Preview wins over DRM: both are terminal, but the preview reason is the
    // one that tells the user what to do about it.
    d = decideAfterPlayback({true, 0, {}, true, true, true, "FULL_REQUIRES_HIGHER_ACCESS_TIER"}, Quality::HiRes);
    CHECK(d.failureCode == ErrorCode::PreviewOnly);  // preview reported ahead of DRM

    // A FULL asset is untouched by any of this.
    d = decideAfterPlayback({true, 0, {}, true, false, false, {}}, Quality::Lossless);
    CHECK(d.action == ResolveAction::Accept);  // full asset still accepted
}
