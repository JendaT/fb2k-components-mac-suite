//
//  PlaylistHost.h
//  foo_simplaylist_mac
//
//  What the viewport and the layout cache ask the host about a playlist, by identity. A slice
//  of playlist_manager, not a wrapper for it: it grows when something needs more. No SDK here,
//  so tests can run against Tests/FakePlaylistHost.h. Integration/SdkPlaylistHost.h is the
//  real one.
//

#pragma once

#include "PlaylistRef.h"

#include <cstddef>
#include <cstdint>
#include <memory>
#include <optional>

namespace simplaylist {

// 64-bit FNV-1a over a track's path bytes, then its subsong, low byte first. A null path counts
// as an empty one. Stored in layout fingerprints from S11 on, so a change here is a format
// change.
inline uint64_t hashTrackLocation(const char *path, uint32_t subsong) {
    const uint64_t kPrime = 0x100000001b3ULL;
    uint64_t hash = 0xcbf29ce484222325ULL;
    if (path) {
        for (const char *p = path; *p; p++) {
            hash ^= (uint8_t)*p;
            hash *= kPrime;
        }
    }
    for (int shift = 0; shift < 32; shift += 8) {
        hash ^= (uint8_t)(subsong >> shift);
        hash *= kPrime;
    }
    return hash;
}

// A playlist's tracks at one moment. Immutable, so it can go to another thread.
class TrackList {
public:
    virtual ~TrackList() = default;
    virtual size_t count() const = 0;
    virtual uint64_t locationHash(size_t i) const = 0;  // hashTrackLocation of track i
};
using TrackListPtr = std::shared_ptr<const TrackList>;

// Main thread only. A ref whose playlist is gone isn't an error: it doesn't exist, has no items
// or focus, and its snapshot is null.
class PlaylistHost {
public:
    virtual ~PlaylistHost() = default;
    virtual std::optional<PlaylistRef> activePlaylist() = 0;
    virtual bool exists(const PlaylistRef &ref) = 0;
    virtual size_t itemCount(const PlaylistRef &ref) = 0;
    virtual TrackListPtr snapshot(const PlaylistRef &ref) = 0;
    virtual std::optional<size_t> focusItem(const PlaylistRef &ref) = 0;
};

}  // namespace simplaylist
