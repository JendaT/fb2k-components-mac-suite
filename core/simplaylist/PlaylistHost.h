//
//  PlaylistHost.h
//  foo_simplaylist_mac
//
//  What the viewport and the layout cache ask the host about a playlist, by identity. A slice
//  of playlist_manager, not a wrapper for it: it grows when something needs more. No SDK here,
//  so tests can run against tests/FakePlaylistHost.h. Integration/SdkPlaylistHost.h is the
//  real one. What list operations ask and do is its sibling, PlaylistEditHost.h.
//

#pragma once

#include "PlaylistRef.h"
#include "common/Base.h"

#include <cstddef>
#include <cstdint>
#include <memory>
#include <optional>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)

// Tracks [begin, end) of a list.
struct IndexRange {
    size_t begin = 0;
    size_t end = 0;

    bool operator==(const IndexRange &) const = default;
};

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
    // Equal for two tracks, in this list or another from the same host, exactly when they are the same host track:
    // the handle in SdkPlaylistHost, the location in the fake. The same file at two places is one track, as it is one
    // handle. Any thread.
    virtual uint64_t identity(size_t i) const = 0;
};
using TrackListPtr = std::shared_ptr<const TrackList>;

// Tracks the metadb says have changed, as on_changed_sorted names them, whatever list they're in.
// Never changed once anyone but its maker holds it (mergeChangedTracks), so it can go to another thread.
// Only the host's own lists can find them, by identity.
class ChangedTracks {
public:
    virtual ~ChangedTracks() = default;
    virtual size_t count() const = 0;
    // Where any of these are in tracks: ranges, sorted and apart, empty if none are. No metadb read, so
    // any thread, and the cost goes by the two lengths, not the tags: one pass over tracks.
    virtual std::vector<IndexRange> positionsIn(const TrackList &tracks) const = 0;
};
using ChangedTracksPtr = std::shared_ptr<const ChangedTracks>;

// How the list after a flush's edits is made from the list before them (PlaylistDelta.h, trackPatchFor), for a host
// that can move what's kept from one to the other instead of copying the whole list again (E1): runs, in the new
// list's order, each kept from the list before or taken from the playlist where it now is.
struct TrackPatch {
    struct Run {
        bool kept = true;  // from the list before, at `from`; otherwise taken from the playlist, at its place in the new list
        size_t from = 0;   // kept: its first track in the list before
        size_t count = 0;
    };
    size_t oldCount = 0;
    size_t newCount = 0;
    std::vector<Run> runs;  // never empty ones, and no two in a row that could be one

    // Tracks it takes from the playlist.
    size_t taken() const {
        size_t total = 0;
        for (const Run &run : runs) total += run.kept ? 0 : run.count;
        return total;
    }
};

// What snapshotPatched made the list from (E1): delta_handles's a.
enum class PatchOutcome : int32_t {
    Copied = 0,    // the whole list, as snapshot: nothing it could build on
    Patched = 1,   // what the patch keeps moved over from the list before, only what it takes read from the playlist
    Mismatch = 2,  // the whole list: the list before didn't have the playlist's tracks at a place the patch keeps them
                   // (patchCheckPlaces, PlaylistDelta.h), so an edit came that no flush brought
};

// Main thread only. A ref whose playlist is gone isn't an error: it doesn't exist, has no items
// or focus, and its snapshot is null.
class PlaylistHost {
public:
    virtual ~PlaylistHost() = default;
    virtual std::optional<PlaylistRef> activePlaylist() = 0;
    virtual bool exists(const PlaylistRef &ref) = 0;
    virtual size_t itemCount(const PlaylistRef &ref) = 0;
    virtual TrackListPtr snapshot(const PlaylistRef &ref) = 0;
    // The list as it is now, from previous, the list as it was before the edits patch describes. When nothing else
    // holds previous and it was taken with every edit before then heard, what patch keeps is moved over and only what
    // it takes is read from the playlist, so an edit of one track doesn't copy the whole list (E1). Otherwise, if the
    // counts don't agree with the playlist's, or if previous hasn't the playlist's tracks at the places
    // patchCheckPlaces gives, snapshot(ref). *outcome says which it was.
    virtual TrackListPtr snapshotPatched(const PlaylistRef &ref, TrackListPtr previous, const TrackPatch &patch,
                                         PatchOutcome *outcome) = 0;
    virtual std::optional<size_t> focusItem(const PlaylistRef &ref) = 0;
    // Two sets of the host's changed tracks as one, each track once, for one lookup that takes both. Either
    // may be null. When earlier is a set this made and nothing else holds it, later's tracks not in it yet are
    // added to it and it's given back: the set a panel keeps waiting for its next lookup grows by what each
    // flush adds, not by the whole set again (FX5). So the caller passes the set it holds as earlier.
    virtual ChangedTracksPtr mergeChangedTracks(const ChangedTracksPtr &earlier, const ChangedTracksPtr &later) = 0;
};

JL_COMPONENT_END
