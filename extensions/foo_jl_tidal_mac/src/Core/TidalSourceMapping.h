//
//  TidalSourceMapping.h
//  foo_jl_tidal_mac
//
//  Pure mappers from TIDAL's models, sign-in state and errors to the shapes
//  of SimPlaylist's source provider API (shared/jl_source_api.h).
//  Foundation-only, unit-tested standalone (Tests/SourceMappingTests.mm):
//  the API header needs the SDK, so the provider shell
//  (Integration/TidalSourceProvider.mm) maps these 1:1.
//

#pragma once

#import <Foundation/Foundation.h>
#import "TidalModels.h"
#include <cstdint>
#include <string>

namespace tidal {

// Copies of jl_source_api.h's v1 values (frozen), so the mapping and the
// engine build without the SDK. TidalSourceProvider.mm asserts that every
// number equals the header's.
enum ts_kind : uint32_t {
    ts_kind_track = 0,
    ts_kind_album = 1,
    ts_kind_artist = 2,
    ts_kind_playlist = 3,
    ts_kind_mix = 4,
    ts_kind_query = 5,
};

enum ts_state : uint32_t {
    ts_state_ready = 0,
    ts_state_signed_out = 1,
    ts_state_offline = 2,
    ts_state_needs_setup = 3,
    ts_state_loading = 4,
};

enum ts_status : uint32_t {
    ts_status_ok = 0,
    ts_status_cancelled = 1,
    ts_status_failed = 2,
    ts_status_query_error = 3,
    ts_status_signed_out = 4,
    ts_status_offline = 5,
    ts_status_rate_limited = 6,
    ts_status_timeout = 7,
};

// Mirrors jl_entity_view's fields, plus the explicit flag.
struct TidalEntityView {
    ts_kind kind = ts_kind_track;
    std::string id;
    std::string location;   // tidal://track/<id> for a track; empty for a container
    uint32_t subsong = 0;
    std::string title;
    std::string subtitle;   // the artist
    std::string detail;     // album and year, track count
    double duration = 0.0;  // seconds
    std::string isrc;
    std::string badge;      // "HI-RES", "ATMOS" or empty
    std::string badgeNote;  // the badge's hover text; empty when there is none
    std::string artwork;    // image URL, empty when there is none
    bool isExplicit = false;
    bool isUnavailable = false;  // a track TIDAL can't stream here
};

// jl_total_unknown.
inline constexpr uint32_t ts_total_unknown = UINT32_MAX;

// How the last token refresh went (JLTidalAuthService lastRefreshError and
// lastRefreshWasTerminal).
enum class TidalRefresh {
    ok,        // it worked, or none was needed yet
    failed,    // transiently: network or server
    rejected,  // TIDAL refused the grant; only a new sign-in helps
};

struct TidalSourceStatus {
    ts_status status = ts_status_ok;
    std::string message;    // the error's own text, for the log; empty for ok and cancelled
    std::string shown;      // words for the user where the status alone would mislead; else empty
};

TidalEntityView entityViewForTrack(JLTidalTrack *track);
TidalEntityView entityViewForAlbum(JLTidalAlbum *album);
TidalEntityView entityViewForArtist(JLTidalArtist *artist);
TidalEntityView entityViewForPlaylist(JLTidalPlaylist *playlist);

// Quality badge. mediaTags decide first: DOLBY_ATMOS gives "ATMOS"; otherwise
// the quality the browser's badge shows (JLTidalBrowserLogic, where mediaTags
// can raise or cap audioQuality) gives "HI-RES" for HI_RES and
// HI_RES_LOSSLESS. Lossless and below get no badge.
std::string qualityBadge(NSString *audioQuality, NSArray<NSString *> *mediaTags);

// Hover text for the ATMOS badge: playback always takes TIDAL's stereo
// version (immersiveaudio=false), so the note says so, and adds "Hi-Res" when
// that stereo version would earn the HI-RES badge under the rule above.
// Empty for any other badge.
std::string qualityBadgeNote(NSString *audioQuality, NSArray<NSString *> *mediaTags);

// 320x320 rendition of a TIDAL image id (album cover, artist picture, square
// playlist image); empty for an id that is not hex digits and hyphens.
std::string artworkURL(NSString *imageID);

// signed_out without a session or after a rejected refresh, decided without
// any request; else ready.
ts_state sourceState(bool hasSession, TidalRefresh lastRefresh);

// TIDAL error codes (TidalErrors.h) to a status: 200 offline, or timeout
// when its underlying error is NSURLErrorTimedOut; 202 rate_limited, 901
// cancelled, 105 signed_out, anything else failed. nil is ok. The sign-in
// errors depend on why:
// - 100/104 without a session or after a rejected refresh: signed_out;
// - 100/104 after a refresh that failed transiently, and any other 104:
//   offline, since signing in again would not help;
// - 100 although the refresh works: failed, shown as "TIDAL refused the
//   sign-in".
// 207 is failed too, shown in the error's own words: "No radio for this
// track".
TidalSourceStatus sourceStatus(NSError *error, bool hasSession, TidalRefresh lastRefresh);

// What to report as a kind's total, given what TIDAL reported (negative when
// absent) and how many rows it sent. Unknown when absent, below the rows, or
// exactly 300, where TIDAL's search is believed to stop counting.
uint32_t sourceTotal(NSInteger reported, size_t rows);

// The user's words for a resolve that ended this way; empty where the host's
// own words fit. The host doesn't tell the statuses of a resolve apart.
std::string resolveMessage(ts_status status);

} // namespace tidal
