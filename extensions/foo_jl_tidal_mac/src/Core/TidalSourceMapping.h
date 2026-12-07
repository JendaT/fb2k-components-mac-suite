//
//  TidalSourceMapping.h
//  foo_jl_tidal_mac
//
//  Pure mappers from TIDAL's models, sign-in state and errors to the shapes
//  of SimPlaylist's source provider API (shared/jl_source_api.h, not in the
//  repo yet). Foundation-only, unit-tested standalone
//  (Tests/SourceMappingTests.mm). When the header lands, the provider shell
//  maps these 1:1.
//

#pragma once

#import <Foundation/Foundation.h>
#import "TidalModels.h"
#include <cstdint>
#include <string>

namespace tidal {

// Local copies of the jl_source_api.h v1 draft values, the same numbers Cloud
// Streamer's cs_* enums use. Replace with the header's enums when it lands;
// the numbers must stay equal to the header's.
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
};

struct TidalSourceStatus {
    ts_status status = ts_status_ok;
    std::string message;    // user-facing; empty for ok and cancelled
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

// hasSession false is signed_out, decided without any request.
ts_state sourceState(bool hasSession);

// TIDAL error codes (TidalErrors.h) to a status: 100/104/105 signed_out,
// 200 offline, 202 rate_limited, 901 cancelled, anything else failed with
// the error's message. nil is ok.
TidalSourceStatus sourceStatus(NSError *error);

} // namespace tidal
