//
//  Models.h
//
//  Data models for Tidal tracks, albums, artists, playlists and playback info
//

#pragma once

#include "common/DateTime.h"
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

JL_COMPONENT_END
