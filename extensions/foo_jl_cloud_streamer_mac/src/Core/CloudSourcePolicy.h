//
//  CloudSourcePolicy.h
//  foo_jl_cloud_streamer_mac
//
//  Pure decisions for the future SoundCloud and Mixcloud search providers:
//  source identity, error and state mapping, the resolve(query) join
//  decision, row mapping and metadata seeding. C++17, header-only, no SDK,
//  so the unit tests compile it standalone.
//

#pragma once

#include "CloudErrors.h"
#include "TrackInfo.h"
#include "URLUtils.h"
#include <algorithm>
#include <cstdint>
#include <string>

namespace cloud_streamer {

// Local copies of the shared/jl_source_api.h v1 draft values. Replace with the
// header's enums when it lands; the numbers must stay equal to the header's.
enum cs_kind : uint32_t {
    cs_kind_track = 0,
    cs_kind_album = 1,
    cs_kind_artist = 2,
    cs_kind_playlist = 3,
    cs_kind_mix = 4,
    cs_kind_query = 5,
};
constexpr uint32_t cs_kind_bit(cs_kind k) { return 1u << (uint32_t)k; }

enum : uint32_t {
    cs_cap_resolve = 1u << 0,
    cs_cap_enter_only = 1u << 1,
    cs_cap_query_syntax = 1u << 2,
    cs_cap_settings = 1u << 3,
};

enum cs_state : uint32_t {
    cs_state_ready = 0,
    cs_state_signed_out = 1,
    cs_state_offline = 2,
    cs_state_needs_setup = 3,
    cs_state_loading = 4,
};

enum cs_context : uint32_t {
    cs_context_list = 0,
    cs_context_single = 1,
};

enum cs_status : uint32_t {
    cs_status_ok = 0,
    cs_status_cancelled = 1,
    cs_status_failed = 2,
    cs_status_query_error = 3,
    cs_status_signed_out = 4,
    cs_status_offline = 5,
    cs_status_rate_limited = 6,
    cs_status_timeout = 7,
};

constexpr const char* kSoundCloudNeedsYtDlp = "SoundCloud needs yt-dlp";
constexpr uint32_t kCloudProviderMaxResults = 50;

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
            identity.caps = cs_cap_enter_only | cs_cap_resolve;
            identity.kinds = cs_kind_bit(cs_kind_track) | cs_kind_bit(cs_kind_query);
            // Above yt-dlp's own 30 s, so the search reports its own timeout first.
            identity.searchDeadlineMs = 35000;
            break;
        case CloudService::Mixcloud:
            identity.name = "Mixcloud";
            identity.caps = cs_cap_resolve;
            identity.kinds = cs_kind_bit(cs_kind_mix) | cs_kind_bit(cs_kind_query);
            identity.debounceMs = 400;
            break;
        default:
            break;
    }
    return identity;
}

// A Mixcloud mix plays alone instead of rolling on to the next hit.
inline cs_context naturalContext(CloudService service, cs_kind kind) {
    return (service == CloudService::Mixcloud && kind == cs_kind_mix) ? cs_context_single : cs_context_list;
}

// Rows to ask a backend for: the host's limit, at least 1, at most 50.
inline int providerMaxResults(uint32_t limit) {
    return (int)std::max<uint32_t>(1, std::min<uint32_t>(limit, kCloudProviderMaxResults));
}

// ---------------------------------------------------------------------------
// Errors and state

struct CloudSearchStatus {
    cs_status status = cs_status_ok;
    std::string message;      // user-facing
    bool needsSetup = false;  // get_state should now report needs_setup
};

inline CloudSearchStatus mapSearchError(CloudService service, JLCloudError code, bool networkDown,
                                        const std::string& message) {
    CloudSearchStatus out;
    auto withMessage = [&](cs_status status) {
        out.status = status;
        out.message = message.empty() ? std::string(errorToString(code)) : message;
    };

    switch (code) {
        case JLCloudError::None:
        case JLCloudError::SearchNoResults:
            out.status = cs_status_ok;  // 0 rows
            break;
        case JLCloudError::SearchCancelled:
        case JLCloudError::Cancelled:
            out.status = cs_status_cancelled;
            break;
        case JLCloudError::SearchTimeout:
        case JLCloudError::Timeout:
            withMessage(cs_status_timeout);
            break;
        case JLCloudError::RateLimited:
            withMessage(cs_status_rate_limited);
            break;
        case JLCloudError::YtDlpNotFound:
        case JLCloudError::YtDlpNotExecutable:
        case JLCloudError::YtDlpInvalidPath:
            out.status = cs_status_failed;
            out.message = kSoundCloudNeedsYtDlp;
            out.needsSetup = true;
            break;
        case JLCloudError::NetworkError:
            // Mixcloud's 20 also covers HTTP and parse failures; offline only when the network is known down.
            withMessage((service == CloudService::SoundCloud || networkDown) ? cs_status_offline
                                                                             : cs_status_failed);
            break;
        default:
            withMessage(cs_status_failed);
            break;
    }
    return out;
}

struct CloudSourceState {
    cs_state state = cs_state_ready;
    std::string reason;
};

// ytDlpUsable: a file check only (YtDlpWrapper::isValidYtDlpBinary), never a subprocess.
inline CloudSourceState stateFor(CloudService service, bool ytDlpUsable) {
    CloudSourceState out;
    if (service == CloudService::SoundCloud && !ytDlpUsable) {
        out.state = cs_state_needs_setup;
        out.reason = kSoundCloudNeedsYtDlp;
    }
    return out;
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

// A search result as plain strings (CloudTrackSeeder builds it from a CloudTrack).
struct CloudRowInput {
    std::string trackId;
    std::string title;
    std::string artist;
    std::string webURL;
    std::string internalURL;
    std::string thumbnailURL;
    double duration = 0.0;
};

// Mirrors jl_entity_view's fields.
struct CloudEntityRow {
    cs_kind kind = cs_kind_track;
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

inline CloudEntityRow mapRow(CloudService service, const CloudRowInput& in) {
    CloudEntityRow row;
    row.kind = (service == CloudService::Mixcloud) ? cs_kind_mix : cs_kind_track;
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
