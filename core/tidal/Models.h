//
//  Models.h
//
//  Data models for Tidal tracks, albums, artists, playlists and playback info
//

#pragma once

#include "common/DateTime.h"
#include "common/Json.h"
#include "tidal/TidalConstants.h"

JL_COMPONENT_BEGIN(tidal)

using OptionalText = std::optional<std::string>;

/// Track metadata model
struct Track {
    std::string id;
    std::string title;
    OptionalText artist;
    OptionalText artistId;  // the main artist's
    OptionalText album;
    OptionalText albumId;  // for "Go to Album"
    OptionalText albumArtist;
    std::int64_t duration = 0;  // seconds
    std::int64_t trackNumber = 0;
    std::int64_t discNumber = 0;
    OptionalText albumArtUrl;
    OptionalText coverId;
    bool isExplicit = false;

    /// Availability, as reported by the catalogue. A region-restricted, withdrawn
    /// or not-yet-released track is listed normally but cannot be streamed; every
    /// other client gates on these before asking for a stream. Default true so an
    /// absent field never hides a playable track.
    bool allowStreaming = true;
    bool streamReady = true;

    /// Edition suffix ("Live", "Remastered", "Kasper Bjorke Remix"...). Without
    /// it "Song" and "Song (Live)" are indistinguishable in a playlist.
    OptionalText version;

    /// The title as it should be shown and tagged: "Title (Version)", or just
    /// the title when there is no version or the title already carries it. Every
    /// remix on a remix album otherwise reads as the same song.
    std::string displayTitle() const;

    /// Every credited artist, in response order. `artist` is just the first.
    std::vector<std::string> allArtists;

    /// Track-level ReplayGain from the catalogue (dB) and peak amplitude.
    /// `hasReplayGain` is false when the response carried neither.
    bool hasReplayGain = false;
    double replayGain = 0;
    double peakAmplitude = 0;
    OptionalText audioQuality;

    /// Formats Tidal actually holds for this track ("LOSSLESS", "HIRES_LOSSLESS",
    /// "MQA", ...). More truthful than audioQuality, which reports the release's
    /// nominal quality even when only a lossy master is streamable. Missing when
    /// the response carried no mediaMetadata at all.
    std::optional<std::vector<std::string>> mediaTags;
    OptionalText isrc;

    /// Tempo and key from the catalogue. bpm is 0 and key/keyScale missing when
    /// the catalogue has none ("UNKNOWN" counts as none). key is TIDAL's spelling
    /// ("C", "CSharp", "Eb"...), keyScale "MAJOR", "MINOR" or a mode name.
    double bpm = 0;
    OptionalText key;
    OptionalText keyScale;
    OptionalText copyright;
    std::optional<WallTime> releaseDate;
    std::int64_t totalTracks = 0;  // from album.numberOfTracks
};

/// Album metadata model
struct Album {
    std::string id;
    std::string title;
    OptionalText artist;
    OptionalText coverId;
    std::int64_t numberOfTracks = 0;
    std::int64_t duration = 0;  // total seconds
    OptionalText audioQuality;
    std::optional<WallTime> releaseDate;
};

/// Artist metadata model
struct Artist {
    std::string id;
    std::string name;
    OptionalText pictureId;
};

/// Playlist metadata model
struct Playlist {
    std::string uuid;
    std::string title;
    OptionalText description;
    std::int64_t numberOfTracks = 0;
    std::int64_t duration = 0;  // total seconds
    OptionalText coverId;
    std::optional<WallTime> lastUpdated;
};

/// A playlist folder as one item of a v2 folders listing names it. A listing
/// returns one level only.
struct PlaylistFolder {
    std::string id;
    std::string name;
};

/// Stream playback info model
struct PlaybackInfo {
    std::string trackId;
    OptionalText streamUrl;
    OptionalText manifestMimeType;
    OptionalText manifest;
    Quality quality = Quality::Low;
    std::int64_t bitDepth = 0;
    std::int64_t sampleRate = 0;
    OptionalText codec;
    bool drmProtected = false;

    /// ReplayGain the stream response carries. fb2k normalises local files and
    /// would otherwise leave TIDAL streams un-normalised in the same playlist.
    bool hasReplayGain = false;
    double trackReplayGain = 0;
    double trackPeakAmplitude = 0;
    bool hasAlbumReplayGain = false;
    double albumReplayGain = 0;
    double albumPeakAmplitude = 0;

    /// TIDAL returned a ~30s sample instead of the full track (assetPresentation
    /// != "FULL"). Absent is treated as PREVIEW, matching tidal-sdk-web: only an
    /// explicit FULL counts as the full asset.
    bool previewOnly = true;

    /// Server's reason for a preview, e.g. "FULL_REQUIRES_SUBSCRIPTION".
    OptionalText previewReason;

    /// DASH (segment-based streaming), only when the API returns a DASH manifest
    /// with a SegmentTemplate (typically LOSSLESS/HiRes). Then streamUrl is
    /// missing, and the decoder substitutes $Number$ = 0..(dashSegmentCount-1)
    /// into dashMediaTemplate to assemble a playable fMP4. Tidal's URL scheme
    /// treats media[$Number$=0] AS the initialization segment, so no separate
    /// init download is needed (see python-tidal DashInfo.get_urls).
    OptionalText dashMediaTemplate;
    std::int64_t dashSegmentCount = 0;

    /// Track length in dashTimescale units (the sample count, as Tidal sets the
    /// timescale to the sample rate); 0 when unknown.
    std::int64_t dashTotalDuration = 0;
    std::int64_t dashTimescale = 0;

    /// Decoded MPD XML, only for DASH manifests. Diagnostics only: the resolver
    /// dumps it to the console when DASH is enabled in prefs.
    OptionalText rawDashManifest;

    /// For display and metadata
    std::string qualityDescription() const;
};

/// Models are shared, not copied, between lists, caches and views.
template <class Model> using Shared = std::shared_ptr<const Model>;
template <class Model> using ListOf = std::vector<Shared<Model>>;

/// Models from the objects of an answer; missing without an id. Fields of the
/// wrong type count as absent, but a count that is null, an array or an object
/// throws std::invalid_argument.
std::optional<Track> readTrack(const Json &json);
std::optional<Album> readAlbum(const Json &json);
std::optional<Artist> readArtist(const Json &json);
std::optional<Playlist> readPlaylist(const Json &json);

/// Id from `data.id`, else the suffix of `trn`; name from `data.name`, else
/// `name`.
std::optional<PlaylistFolder> readPlaylistFolder(const Json &json);

/// Throws std::invalid_argument also for a quality, manifest or address that is
/// no text.
PlaybackInfo readPlaybackInfo(const Json &json, std::string trackId, Quality requestedQuality);

JL_COMPONENT_END
