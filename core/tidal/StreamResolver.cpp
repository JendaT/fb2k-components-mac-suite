//
//  StreamResolver.cpp
//

#include "tidal/StreamResolver.h"

#include "common/Text.h"
#include "tidal/MetadataSeed.h"
#include "tidal/StreamResolutionPolicy.h"
#include "tidal/TidalLog.h"
#include <algorithm>

JL_COMPONENT_BEGIN(tidal)

static constexpr std::size_t kMaxDumpedManifest = 4096;  // UTF-16 units

// The queries of a manifest's addresses are signatures. Each ends with its
// attribute or text; the "?" of "<?xml ... ?>" begins none.
static std::string withoutQueries(std::string_view xml) {
    std::string result;
    bool isInTag = false;
    char quote = 0;  // the one that opened the attribute
    for (std::size_t at = 0; at < xml.size();) {
        const char c = xml[at];
        const bool isMarkup = isInTag && !quote && (xml[at - 1] == '<' || xml.substr(at + 1).starts_with('>'));
        if (c == '?' && !isMarkup) {
            result += "?...";
            const std::size_t tag = std::min(xml.find('<', at), xml.size());
            at = quote ? std::min(xml.find(quote, at), xml.size()) : tag;
            // A quote behind the next tag may be another address's: show nothing up to the tag after it.
            if (at > tag) at = std::min(xml.find('<', at), xml.size());
            continue;
        }
        if (c == '<') {
            isInTag = true;
            quote = 0;
        } else if (isInTag && quote) {
            if (c == quote) quote = 0;
        } else if (isInTag && (c == '"' || c == '\'')) {
            quote = c;
        } else if (c == '>') {
            isInTag = false;
        }
        result += c;
        ++at;
    }
    return result;
}

// The ground truth for a report about segmented streams.
static void dumpManifest(const PlaybackInfo &info, bool isDashEnabled) {
    if (!info.rawDashManifest || !isDashEnabled || !isDebugLoggingCached()) return;
    const std::string &document = *info.rawDashManifest;
    logInfo(("DASH MPD raw (len=" + std::to_string(text::utf16Length(document)) + "):\n" +
             std::string(text::prefixUtf16(withoutQueries(document), kMaxDumpedManifest))).c_str());
}

static void logFallback(const ResolveDecision &decision, const std::string &trackId, const std::string &quality) {
    if (decision.failureCode == ErrorCode::PreviewOnly) {
        logError(("Track " + trackId + ": " + decision.failureMessage).c_str());
    } else if (decision.failureCode == ErrorCode::DRMProtected) {
        logInfo(("Quality " + quality + " is DRM-protected for track " + trackId + "; falling back").c_str());
    } else {
        logInfo(("Quality " + quality + " unavailable for track " + trackId +
                 " (no direct URL and no DASH SegmentTemplate); falling back").c_str());
    }
}

struct StreamResolver::State : std::enable_shared_from_this<State> {
    State(ApiClient a, std::shared_ptr<Clock> c, std::shared_ptr<StreamCache> s, StreamHost h)
        : api(std::move(a)), clock(std::move(c)), streams(std::move(s)), host(std::move(h)) {}

    const ApiClient api;
    const std::shared_ptr<Clock> clock;
    const std::shared_ptr<StreamCache> streams;
    const StreamHost host;
    std::mutex mutex;
    TrackCache tracks;

    Shared<Track> cachedTrack(const std::string &trackId) {
        const std::lock_guard lock(mutex);
        const auto it = tracks.find(trackId);
        return it == tracks.end() ? nullptr : it->second;
    }

    void resolve(const std::string &trackId, Quality quality, StreamDone done) {
        logDebug("Trying quality " + std::string(qualityName(quality)) + " for track " + trackId);

        // Read before the request: its answer may come after foobar2000 has torn
        // down the settings.
        const bool isDashEnabled = host.isDashEnabled();
        api.playbackInfo(trackId, quality, [=, self = shared_from_this(), done = std::move(done)](
                                               const Json *json, const std::optional<Failure> &failure) {
            const std::string name(qualityName(quality));
            if (failure) {
                const ErrorCode code = failure->code.value_or(ErrorCode::Internal);
                logDebug("Quality " + name + ": API error " + std::to_string(static_cast<int>(code)) + " - " + failure->message);
                const ResolveDecision decision = decideAfterError(code, quality);
                if (decision.action == ResolveAction::RetryLower) return self->resolve(trackId, decision.nextQuality, done);
                return done(nullptr, failure);
            }

            const auto info = std::make_shared<const PlaybackInfo>(readPlaybackInfo(*json, trackId, quality));
            dumpManifest(*info, isDashEnabled);
            const std::string mediaTemplate = info->dashMediaTemplate.value_or("");
            const std::string previewReason = info->previewReason.value_or("");
            const ResolveDecision decision = decideAfterPlayback({.hasDirectUrl = info->streamUrl.has_value(),
                                                                  .dashSegmentCount = info->dashSegmentCount,
                                                                  .dashMediaTemplate = mediaTemplate,
                                                                  .dashEnabled = isDashEnabled,
                                                                  .drmProtected = info->drmProtected,
                                                                  .previewOnly = info->previewOnly,
                                                                  .previewReason = previewReason},
                                                                 quality);
            if (decision.action != ResolveAction::Accept) {
                logFallback(decision, trackId, name);
                if (decision.action == ResolveAction::RetryLower) return self->resolve(trackId, decision.nextQuality, done);
                return done(nullptr, Failure{decision.failureCode, decision.failureMessage});
            }

            // Tidal answers a request for a tier a track does not carry with HIGH
            // rather than the track's real maximum, and asking lower does not help
            // (verified: an explicit LOSSLESS request for such a track still
            // returns HIGH). So report what we got and move on -- no extra requests.
            logInfo(("Resolved track " + trackId + " at " + info->qualityDescription() +
                     (info->quality >= quality ? "" : " (" + name + " not available for this track)")).c_str());
            done(info, std::nullopt);
        });
    }
};

StreamResolver::StreamResolver(ApiClient api, std::shared_ptr<Clock> clock, std::shared_ptr<StreamCache> streams, StreamHost host)
    : state_(std::make_shared<State>(std::move(api), std::move(clock), std::move(streams), std::move(host))) {}

void StreamResolver::shutdown() const {
    state_->streams->shutdown();
    {
        const std::lock_guard lock(state_->mutex);
        state_->tracks.clear();
    }
    logDebug("StreamResolver shutdown");
}

void StreamResolver::resolveStream(const std::string &trackId, StreamDone done) const {
    resolveStream(trackId, state_->host.preferredQuality(), std::move(done));
}

void StreamResolver::resolveStream(const std::string &trackId, Quality quality, StreamDone done) const {
    // The cache is keyed by the quality that was ASKED for, not the one the
    // cascade landed on: a HI_RES_LOSSLESS request that fell back to LOSSLESS
    // must hit next time it is asked for HI_RES_LOSSLESS, or it re-runs the
    // whole cascade on every play.
    if (const auto cached = state_->streams->get(trackId, quality, state_->clock->wall())) return done(cached, std::nullopt);

    // Availability is known before any stream request when the track came from
    // a list response. A withdrawn or region-locked track otherwise costs a
    // 404, or five playbackinfo requests down the cascade for a 403, every time
    // it is played AND again on every prefetch.
    const Shared<Track> known = state_->cachedTrack(trackId);
    if (known && (!known->allowStreaming || !known->streamReady)) {
        logInfo(("Track " + trackId + " is not streamable (allowStreaming=" + std::to_string(known->allowStreaming) +
                 " streamReady=" + std::to_string(known->streamReady) + ")").c_str());
        return done(nullptr, Failure{ErrorCode::StreamNotAvailable, "Track is not available for streaming"});
    }

    // Taken before the request: a sign-in clears the cache meanwhile, and this
    // answer, resolved with the previous session, must not return.
    const std::uint64_t epoch = state_->streams->currentEpoch();
    state_->host.ensureValidToken([=, state = state_, done = std::move(done)](const std::optional<Failure> &tokenFailure) {
        if (tokenFailure) return done(nullptr, tokenFailure);
        state->resolve(trackId, quality, [=](const Shared<PlaybackInfo> &info, const std::optional<Failure> &failure) {
            if (info) state->streams->set(trackId, quality, info, state->clock->wall(), epoch);
            done(info, failure);
        });
    });
}

void StreamResolver::forgetStreams(const std::string &trackId) const { state_->streams->removeTrack(trackId); }

void StreamResolver::fetchTrack(const std::string &trackId, TrackDone done) const {
    logDebug("getMetadataForTrackID: " + trackId);
    if (const Shared<Track> cached = cachedTrack(trackId)) {
        logDebug("getMetadataForTrackID: returning cached metadata");
        return done(cached, std::nullopt);
    }
    state_->host.ensureValidToken([trackId, state = state_, done = std::move(done)](const std::optional<Failure> &tokenFailure) {
        if (tokenFailure) {
            logDebug("getMetadataForTrackID: token error: " + tokenFailure->message);
            return done(nullptr, tokenFailure);
        }
        logDebug("getMetadataForTrackID: token valid, fetching from API");
        state->api.trackMetadata(trackId, [trackId, state, done](const Json *json, const std::optional<Failure> &failure) {
            if (failure) {
                logDebug("getMetadataForTrackID: API error: " + failure->message);
                return done(nullptr, failure);
            }
            logDebug("getMetadataForTrackID: got JSON with " + std::to_string(json->asObject()->size()) + " keys");
            Shared<Track> track;
            if (auto read = readTrack(*json)) track = std::make_shared<const Track>(std::move(*read));
            logDebug("getMetadataForTrackID: parsed track - title=" + (track ? track->title : "(nil)") +
                     ", artist=" + (track ? track->artist.value_or("(nil)") : "(nil)"));
            {
                const std::lock_guard lock(state->mutex);
                cacheTrack(state->tracks, trackId, track, kTrackCacheLimit);
            }
            done(track, std::nullopt);
        });
    });
}

void StreamResolver::seedTracks(const ListOf<Track> &tracks) const {
    if (tracks.empty()) return;
    std::size_t known = 0;
    {
        const std::lock_guard lock(state_->mutex);
        tidal::seedTracks(state_->tracks, tracks, kTrackCacheLimit);
        known = state_->tracks.size();
    }
    logDebug("Seeded metadata cache with " + std::to_string(tracks.size()) + " track(s), now " + std::to_string(known));
}

Shared<Track> StreamResolver::cachedTrack(const std::string &trackId) const {
    return trackId.empty() ? nullptr : state_->cachedTrack(trackId);
}

JL_COMPONENT_END
