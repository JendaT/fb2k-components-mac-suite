#include "tidal/StreamResolutionPolicy.h"

JL_COMPONENT_BEGIN(tidal)
namespace {

ResolveDecision lowerOr(Quality quality, ErrorCode reason, const char* message) {
    const Quality next = nextLowerQuality(quality);
    if (next != quality) return {ResolveAction::RetryLower, next, reason, {}};
    return {ResolveAction::Fail, quality, reason, message};
}

}

Quality nextLowerQuality(Quality quality) {
    switch (quality) {
        // HI_RES (MQA) is skipped: TIDAL retired MQA on 2024-07-24, the
        // official SDK marks the value deprecated, and python-tidal removed it
        // outright. Asking for it costs a round trip that can only answer with
        // something else. Responses that still say HI_RES are parsed normally.
        case Quality::HiResLossless: return Quality::Lossless;
        case Quality::HiRes: return Quality::Lossless;
        case Quality::Lossless: return Quality::High;
        case Quality::High: return Quality::Low;
        case Quality::Low: return Quality::Low;  // No lower quality
    }
    return quality;
}

ResolveDecision decideAfterError(ErrorCode error, Quality quality) {
    // Only fall back for subscription/quality errors (403). Auth errors
    // (401), network errors, rate limiting, and server errors should not
    // trigger fallback -- they'll fail at every quality level.
    if (error == ErrorCode::SubscriptionRequired) {
        const Quality next = nextLowerQuality(quality);
        if (next != quality) return {ResolveAction::RetryLower, next, ErrorCode::SubscriptionRequired, {}};
    }
    return {ResolveAction::PropagateError, quality, ErrorCode::Internal, {}};
}

ResolveDecision decideAfterPlayback(const PlaybackShape& playback, Quality quality) {
    // A preview is a full, well-formed, playable response carrying ~30s of
    // audio. Retrying lower would just fetch another sample, and accepting it
    // hands fb2k a track that stops a third of the way through a seekbar built
    // from catalogue duration. Fail with the server's own reason instead.
    if (playback.previewOnly) {
        std::string message = "TIDAL returned a preview clip, not the full track";
        if (!playback.previewReason.empty()) message += " (" + std::string(playback.previewReason) + ")";
        return {ResolveAction::Fail, quality, ErrorCode::PreviewOnly, std::move(message)};
    }

    const bool hasDash = playback.dashEnabled && playback.dashSegmentCount > 0 && !playback.dashMediaTemplate.empty();
    if (!playback.hasDirectUrl && !hasDash) {
        return lowerOr(quality, ErrorCode::StreamNotAvailable, "No stream URL in response at any quality");
    }
    if (playback.drmProtected) {
        return lowerOr(quality, ErrorCode::DRMProtected, "Track is DRM protected at all quality levels");
    }
    return {ResolveAction::Accept, quality, ErrorCode::Internal, {}};
}

JL_COMPONENT_END
