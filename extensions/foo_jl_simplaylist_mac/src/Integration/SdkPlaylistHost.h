//
//  SdkPlaylistHost.h
//  foo_simplaylist_mac
//
//  PlaylistHost on playlist_manager. The GUID calls are playlist_manager_v5 (since 2.0). Without
//  it no playlist has a ref, so nothing exists and nothing is active.
//

#pragma once

#include "../fb2k_sdk.h"
#include "../Core/DetectionCore.h"
#include "../Core/PlaylistHost.h"

namespace simplaylist {

// The handles behind a list from SdkPlaylistHost, for as long as that list lasts. Any thread. A list
// from anywhere else throws std::bad_cast.
const metadb_handle_list &handlesOf(const TrackList &tracks);

// on_changed_sorted's tracks, found in one of SdkPlaylistHost's lists by identity: no metadb read and
// no reference counted, so on any thread. Holds them until the last owner lets go, which on a worker
// needs its place in the shutdown gate first.
ChangedTracksPtr makeChangedTracks(std::shared_ptr<const metadb_handle_list> changed);

// Two of makeChangedTracks's sets, or of this one's, as one, each track once, for one lookup that takes both. Either may
// be null. A set this made that nothing but earlier holds is added to in place and given back, so merging into it goes
// by what later adds (PlaylistHost::mergeChangedTracks). Main thread, as it counts references.
ChangedTracksPtr mergeChangedTracks(const ChangedTracksPtr &earlier, const ChangedTracksPtr &later);

class SdkPlaylistHost final : public PlaylistHost {
public:
    std::optional<PlaylistRef> activePlaylist() override;
    bool exists(const PlaylistRef &ref) override;
    size_t itemCount(const PlaylistRef &ref) override;
    // Keeps its handles until the last owner lets go. A worker that owns one needs its place in
    // the shutdown gate first (GateHeld, ShutdownGate.h).
    TrackListPtr snapshot(const PlaylistRef &ref) override;
    // Moves what patch keeps from previous, which nothing else may hold, and reads only what it takes, with one
    // enumeration of the playlist over those places. A list taken while a note waited for its flush may hold an edit
    // patch is about, so it's never built on: snapshot instead, as for anything else that doesn't add up. Before it
    // moves anything, previous's handles at patchCheckPlaces are held to the playlist's, one O(1) get each, at most 96:
    // one that differs is an edit no flush brought, and the whole list is copied.
    TrackListPtr snapshotPatched(const PlaylistRef &ref, TrackListPtr previous, const TrackPatch &patch,
                                 PatchOutcome *outcome) override;
    std::optional<size_t> focusItem(const PlaylistRef &ref) override;
    // The free function above. Main thread, as it counts references.
    ChangedTracksPtr mergeChangedTracks(const ChangedTracksPtr &earlier, const ChangedTracksPtr &later) override {
        return simplaylist::mergeChangedTracks(earlier, later);
    }

    // The same by a number just looked up. Never null: a number past the end is an empty list.
    TrackListPtr snapshotAt(t_size index);

    // For the calls that still go by number, until phase 4 moves them behind this class. A number
    // is only good until the set of playlists next changes, so look it up where it's used.
    // SIZE_MAX when the playlist is gone.
    t_size indexOf(const PlaylistRef &ref);
    // Null when there's no playlist at that number, SIZE_MAX included.
    std::optional<PlaylistRef> refAt(t_size index);
};

}  // namespace simplaylist
