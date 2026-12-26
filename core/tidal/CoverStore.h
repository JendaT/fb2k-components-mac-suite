//
//  CoverStore.h
//
//  Covers for foobar2000, as TIDAL sends them. All tracks of an album share
//  one, so without the store a 15-track album would download the same 100 to
//  300 KB 15 times.
//

#pragma once

#include "common/Collections.h"
#include "common/Http.h"
#include "tidal/StreamResolver.h"

JL_COMPONENT_BEGIN(tidal)

/// How long an image may take, for clients that have these times of their own.
inline constexpr Millis kCoverIdleTimeout{10000};
inline constexpr Millis kCoverTotalTimeout{15000};

/// Any thread.
class CoverStore {
public:
    CoverStore(StreamResolver tracks, std::shared_ptr<HttpClient> http) : tracks_(std::move(tracks)), http_(std::move(http)) {}
    CoverStore(const CoverStore &) = delete;
    CoverStore &operator=(const CoverStore &) = delete;

    struct Answer {
        SharedBytes image;  // null when there is none, or it could not be had
        bool wasAborted = false;
    };
    /// The front cover of a track's album, 640 pixels wide. Waits for TIDAL, up
    /// to 10 seconds for the track and 15 for the image.
    Answer coverOfTrack(const std::string &trackId, const std::function<bool()> &isAborted);

private:
    SharedBytes kept(const std::string &coverId);
    Answer download(const std::string &coverId, const std::string &url, const std::function<bool()> &isAborted);

    const StreamResolver tracks_;
    const std::shared_ptr<HttpClient> http_;
    std::mutex mutex_;
    BoundedCache<std::string, SharedBytes> images_{0, 16 * 1024 * 1024};
};

JL_COMPONENT_END
