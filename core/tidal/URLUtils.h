//
//  URLUtils.h
//
//  URL parsing utilities for tidal:// protocol
//

#pragma once

#include "tidal/TidalConstants.h"
#include <span>

JL_COMPONENT_BEGIN(tidal)

/// Type of Tidal content
enum class ContentType {
    Unknown,
    Track,
    Album,
    Playlist,
    Artist
};

/// Parsed Tidal URL
struct TidalUrl {
    ContentType type = ContentType::Unknown;
    std::string id;
    std::string originalUrl;

    /// Quality pinned on this entry via "?q=<token>", empty when the entry
    /// carries no pin and playback should follow the global preference.
    std::optional<Quality> quality;

    bool isValid() const { return type != ContentType::Unknown && !id.empty(); }
};

/// Parse a tidal:// URL
/// Supports formats:
///   - tidal://track/123456
///   - tidal://track/123456?q=LOSSLESS   (quality pinned on the entry)
///   - tidal://album/123456
///   - tidal://playlist/abc-def-123
///   - https://tidal.com/browse/track/123456
///   - https://listen.tidal.com/track/123456
std::optional<TidalUrl> parseUrl(std::string_view url);

/// Convert internal tidal:// URL back to external URL
std::string externalUrl(const TidalUrl &url);

/// Internal URL for a track ID, with a pinned quality "tidal://track/123456?q=LOSSLESS".
/// The pin is a request, not a guarantee: resolution still falls back when
/// Tidal does not carry that tier.
std::string trackUrl(std::string_view trackId, std::optional<Quality> quality = std::nullopt);

/// Public share link for a track ID, "https://tidal.com/browse/track/<id>",
/// which opens in a web browser or the TIDAL app. Built by externalUrl.
std::string trackShareUrl(std::string_view trackId);

/// Share links for the TIDAL tracks among `paths` (tidal://track/... or a
/// tidal.com track link), in order, one per distinct link. Anything else is
/// skipped, and a "?q=" quality pin does not reach the link.
std::vector<std::string> trackShareUrls(std::span<const std::string> paths);

/// Check if a path is a Tidal URL of any kind (track, album, playlist, artist,
/// internal or tidal.com web form).
bool isTidalUrl(std::string_view path);

/// Whether a path is a PLAYABLE Tidal location, i.e. a track. An album,
/// playlist or artist URL is a Tidal URL but not something the decoder can
/// open, and claiming one only admits an entry into a playlist that dies at
/// play time. A web track URL is resolvable and therefore accepted here.
bool isPlayableTrackUrl(std::string_view path);

/// Whether text can be a TIDAL location at all: only tidal: and https: can.
/// Checking first keeps local files and ordinary search text away from the
/// parser, which logs (at debug level) everything it cannot read.
bool mayBeTidalUrl(std::string_view text);

/// The decoded path of a URL without a slash at the end, split at "/". Nothing
/// if the text is no URL or its path can't be decoded.
std::optional<std::vector<std::string>> urlPathParts(std::string_view url);

/// What the log may show of a stream address, whose query is a signature: its
/// host, or the last part of its path. "?" if there is none.
std::string loggedHost(std::string_view url);
std::string loggedFileName(std::string_view url);

JL_COMPONENT_END
