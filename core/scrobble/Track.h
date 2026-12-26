//
//  Track.h
//  foo_jl_scrobble_mac
//
//  A track to scrobble, as it waits in the queue
//

#pragma once

#include "common/DateTime.h"

JL_COMPONENT_BEGIN(scrobble)

/// Unix time without the fraction, as Last.fm wants it
inline std::int64_t wholeSeconds(WallTime t) { return std::chrono::duration_cast<std::chrono::seconds>(t.time_since_epoch()).count(); }

struct Track {
    enum class Status : std::int64_t {              // the numbers are stored
        Queued = 0,
        InFlight = 1,
        Submitted = 2,
        Failed = 3
    };

    // Required; empty means missing
    std::string artist;
    std::string title;

    // Missing and empty are stored differently, but never sent
    std::optional<std::string> album;
    std::optional<std::string> albumArtist;
    std::int64_t trackNumber = 0;
    std::optional<std::string> musicBrainzId;

    std::int64_t duration = 0;                      // seconds
    std::int64_t timestamp = 0;                     // Unix time when playback started
    std::int64_t queuedTime = 0;                    // Unix time when it entered the queue; 0 in files from before 1.5.0

    std::string submissionId;                       // copies of a track share it
    Status status = Status::Queued;
    std::int64_t retryCount = 0;
    std::optional<std::string> lastError;

    /// Required fields, their length (in UTF-16 units), duration and timestamp
    bool isValid(std::int64_t nowSeconds) const;

    /// artist|title|timestamp
    std::string deduplicationKey() const;

    /// "Artist - Title"
    std::string displayText() const;

    bool operator==(const Track&) const = default;
};

/// A new track with its own submission id, stamped with `now`
Track makeTrack(std::string artist, std::string title, std::int64_t duration, WallTime now);

JL_COMPONENT_END
