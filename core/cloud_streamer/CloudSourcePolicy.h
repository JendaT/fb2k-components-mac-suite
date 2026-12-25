//
//  CloudSourcePolicy.h
//  foo_jl_cloud_streamer_mac
//
//  Pure decisions for the SoundCloud and Mixcloud search sources: identity,
//  error and state mapping, the resolve(query) join decision, row mapping and
//  metadata seeding. Header-only. The enums are jl_source_api.h's; the unit
//  tests compile it against Tests/FakeSDK.
//

#pragma once

#include "cloud_streamer/CloudErrors.h"
#include "CoreNamespace.h"
#include "cloud_streamer/TrackInfo.h"
#include "cloud_streamer/URLUtils.h"
#include "../../../../shared/jl_source_api.h"
#include <cstdint>
#include <string>

namespace cloud_streamer {

constexpr const char* kSoundCloudNeedsYtDlp = "SoundCloud needs yt-dlp";
constexpr const char* kYtDlpNotWorking = "yt-dlp isn't working";

// What every search asks its backend for, whatever the host's limit: Return
// then takes the whole result from the search already made.
constexpr int kCloudProviderMaxResults = 50;

// ---------------------------------------------------------------------------
// Identity

struct CloudSourceIdentity {
    const char* name = "";
    uint32_t caps = 0;
    uint32_t kinds = 0;
    uint32_t debounceMs = 0;
    uint32_t searchDeadlineMs = 0;   // 0 = the host's default
    uint32_t resolveDeadlineMs = 0;  // 0 = the host's default
};

inline CloudSourceIdentity identityFor(CloudService service) {
    CloudSourceIdentity identity;
    switch (service) {
        case CloudService::SoundCloud:
            identity.name = "SoundCloud";
            // One yt-dlp run per query, so searched on Return only.
            identity.caps = jl_cap_enter_only | jl_cap_resolve | jl_cap_settings;
            identity.kinds = jl_kind_bit(jl_kind_track);
            // Above searchTimeoutSeconds and a 5 s version check, so the
            // search reports its own timeout first.
            identity.searchDeadlineMs = 35000;
            break;
        case CloudService::Mixcloud:
            identity.name = "Mixcloud";
            identity.caps = jl_cap_resolve;
            identity.kinds = jl_kind_bit(jl_kind_mix);
            identity.debounceMs = 400;
            break;
        default:
            break;
    }
    return identity;
}

// The one kind of row the service gives.
inline jl_entity_kind rowKind(CloudService service) {
    return service == CloudService::Mixcloud ? jl_kind_mix : jl_kind_track;
}

// A Mixcloud mix plays alone instead of rolling on to the next hit.
inline jl_context naturalContext(CloudService service, jl_entity_kind kind) {
    return (service == CloudService::Mixcloud && kind == jl_kind_mix) ? jl_context_single : jl_context_list;
}

// The search's own limit, below the host's deadline (15 s by default).
inline int searchTimeoutSeconds(CloudService service) {
    return service == CloudService::Mixcloud ? 12 : 28;
}

// ---------------------------------------------------------------------------
// Errors and state

// How a search ended. Both messages are user-facing, "" where the host's own
// words are used. The backend's raw text belongs in the console: yt-dlp's is
// long and repeats the search text.
struct CloudSearchStatus {
    jl_source_status status = jl_source_ok;
    std::string message;         // for on_done
    std::string resolveMessage;  // for on_resolved
};

inline CloudSearchStatus mapSearchError(CloudService service, JLCloudError code, bool networkDown) {
    const std::string name = identityFor(service).name;
    switch (code) {
        case JLCloudError::None:
        case JLCloudError::SearchNoResults:
            return {jl_source_ok, "", ""};  // 0 rows
        case JLCloudError::SearchCancelled:
        case JLCloudError::Cancelled:
            return {jl_source_cancelled, "", ""};
        case JLCloudError::SearchTimeout:
        case JLCloudError::Timeout:
            return {jl_source_timeout, "", ""};
        case JLCloudError::RateLimited:
            return {jl_source_rate_limited, "", name + " is busy"};
        case JLCloudError::YtDlpNotFound:
        case JLCloudError::YtDlpNotExecutable:
        case JLCloudError::YtDlpInvalidPath:
            return {jl_source_failed, kYtDlpNotWorking, kYtDlpNotWorking};
        default:
            if (networkDown) return {jl_source_offline, "", name + " is offline"};
            return {jl_source_failed, "", ""};
    }
}

struct CloudSourceState {
    jl_source_state state = jl_state_ready;
    std::string reason;  // "": the host's own words
};

// ytDlpUsable: a file check only (YtDlpWrapper::isValidYtDlpBinary), never a
// subprocess. Setup comes first: it is needed whatever the network does.
inline CloudSourceState stateFor(CloudService service, bool ytDlpUsable, bool networkDown) {
    if (service == CloudService::SoundCloud && !ytDlpUsable) return {jl_state_needs_setup, kSoundCloudNeedsYtDlp};
    if (networkDown) return {jl_state_offline, ""};
    return {jl_state_ready, ""};
}

// ---------------------------------------------------------------------------
// resolve(query)

enum class ResolveQueryPlan {
    Join,        // the search for this text is still running: wait for it, start nothing
    ReturnLast,  // this text's search finished last: return its result
    Run          // start a search
};

// Empty strings mean "none".
inline ResolveQueryPlan resolveQueryPlan(const std::string& text, const std::string& runningText,
                                         const std::string& lastFinishedText) {
    if (text.empty()) return ResolveQueryPlan::Run;
    if (text == runningText) return ResolveQueryPlan::Join;
    if (text == lastFinishedText) return ResolveQueryPlan::ReturnLast;
    return ResolveQueryPlan::Run;
}

// ---------------------------------------------------------------------------
// Rows and metadata

// A search result as plain strings (CloudRowMapper builds it from a CloudTrack).
struct CloudRowInput {
    std::string trackId;
    std::string title;
    std::string artist;
    std::string webURL;
    std::string internalURL;
    std::string thumbnailURL;
    double duration = 0.0;
};

// jl_entity_view with strings of its own.
struct CloudEntityRow {
    jl_entity_kind kind = jl_kind_track;
    std::string id;
    std::string location;
    uint32_t subsong = 0;
    std::string title;
    std::string subtitle;
    std::string detail;
    double duration = 0.0;
    std::string isrc;
    std::string badge;
    std::string artwork;
};

inline std::string playableLocation(const CloudRowInput& in) {
    return in.internalURL.empty() ? in.webURL : in.internalURL;
}

// Whether playback takes the location: one track or mix under the internal
// scheme, not a profile, a playlist or an API address.
inline bool isPlayableRow(const std::string& location) {
    return URLUtils::isInternalScheme(location) && URLUtils::isPlayableType(URLUtils::parseURL(location).type);
}

// on_resolved's message for refs that gave no track; "" for none.
inline std::string notFoundMessage(CloudService service, size_t count) {
    if (count == 0) return "";
    const bool mixes = rowKind(service) == jl_kind_mix;
    const char* noun = count == 1 ? (mixes ? " mix" : " track") : (mixes ? " mixes" : " tracks");
    return std::to_string(count) + noun + " couldn't be found";
}

inline CloudEntityRow mapRow(CloudService service, const CloudRowInput& in) {
    CloudEntityRow row;
    row.kind = rowKind(service);
    row.id = in.trackId;
    row.location = playableLocation(in);
    row.title = in.title;
    row.subtitle = in.artist;
    row.duration = in.duration;
    row.artwork = in.thumbnailURL;
    return row;
}

// The MetadataCache entry for a row, keyed by its location (empty when the row has none).
inline TrackInfo seedInfoFor(const CloudRowInput& in) {
    TrackInfo info;
    info.internalURL = playableLocation(in);
    info.webURL = in.webURL;
    info.title = in.title;
    info.artist = in.artist;
    info.duration = in.duration;
    info.thumbnailURL = in.thumbnailURL;
    info.service = URLUtils::getService(info.internalURL);
    return info;
}

} // namespace cloud_streamer
