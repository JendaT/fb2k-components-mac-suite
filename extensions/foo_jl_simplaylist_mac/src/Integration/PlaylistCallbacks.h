//
//  PlaylistCallbacks.h
//  foo_simplaylist_mac
//
//  Callback handlers for playlist and playback events
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "../fb2k_sdk.h"
#include "simplaylist/PlaylistRef.h"
#include "../Core/CoreNames.h"

#include <optional>

@class SimPlaylistController;

// Callback manager for controller registration
class SimPlaylistCallbackManager {
public:
    static SimPlaylistCallbackManager& instance();

    void registerController(SimPlaylistController* controller);
    // Its watch goes too (setWatched).
    void unregisterController(SimPlaylistController* controller);

    // The playlist a bound panel shows (D207, p7-design 3.2), nullopt for none, in place of what it showed before. For
    // bound panels only (SimPlaylistPanelSide::showing). The first panel to show a playlist this way makes the bound
    // callback (simplaylist_bound_playlist_callback), the last to stop deletes it; with no bound panel there is none.
    // Nothing is made once on_quit has begun. Main thread.
    void setWatched(SimPlaylistController *controller, const std::optional<simplaylist::PlaylistRef> &ref);
    // A bound panel shows this playlist now (setWatched). Main thread.
    bool isWatched(const simplaylist::PlaylistRef &ref) const;

    // Playlist event dispatch
    void onPlaylistSwitched();
    // The active playlist's items. Inside the host's callback, where the mask and the order are
    // good: each is noted for the next flush at once.
    void onItemsAdded(t_size base, t_size count);
    void onItemsRemoved(const bit_array &mask, t_size oldCount, t_size newCount);
    void onItemsReordered(const t_size *order, t_size count);
    void onItemsModified(const bit_array &mask);
    // Other tracks in the same places: a modify, as far as groups go, whose delta says its tracks moved (P9-D14).
    void onItemsReplaced(const bit_array &mask);
    // The set of playlists changed (created / removed / reordered). Numbers have moved, and the
    // active playlist may be another one by now.
    void onPlaylistSetChanged();
    // The active playlist's selection and focus, from the panels' own callback: to every panel, with the active
    // playlist's ref while a bound panel shows a playlist (only a bound panel reads it), nullopt otherwise.
    void onSelectionChanged();
    void onFocusChanged(t_size from, t_size to);
    // A watched playlist's, while another is active, from the bound callback: to every panel, marked bound, which only
    // a bound panel showing ref takes (PlaylistViewportSession::takesChangeIn).
    void onBoundSelectionChanged(const simplaylist::PlaylistRef &ref);
    void onBoundFocusChanged(const simplaylist::PlaylistRef &ref, t_size from, t_size to);
    // A watched playlist was renamed, active or not, from the bound callback (W7): to every panel, which reads its band's
    // name again if it shows ref (-[SimPlaylistController handlePlaylistRenamed:]).
    void onBoundRenamed(const simplaylist::PlaylistRef &ref);

    // Hands every panel what the item and metadb callbacks have noted since the last flush, as one
    // change, if anything's waiting. The first note arms a hop that calls this, and every other event's
    // handlers call it before they run, so none of them reads rows the host has already changed.
    // Main thread.
    void flushPendingNow();
    // Something has been noted that no flush has taken yet: a list taken now may already hold an edit the next
    // flush will bring (SdkPlaylistHost::snapshotPatched). Main thread.
    bool changesPending() const;

    // Playback event dispatch
    void onPlaybackNewTrack(metadb_handle_ptr track);
    void onPlaybackStopped();

    // Queue event dispatch
    void onQueueChanged();

    // Tracks whose tags were read or changed, from on_changed_sorted: noted for the next flush,
    // beside the item events, so a tag edit's note and its playlist's modify are one refresh.
    void onMetadbChanged(metadb_handle_list_cref changed);

    // Lifecycle - call from initquit
    void initCallbacks();
    void shutdownCallbacks();

    // Save group cache for all registered controllers (called during shutdown)
    void onShutdown();

private:
    SimPlaylistCallbackManager() = default;
};

// Convenience functions
void SimPlaylistCallbackManager_registerController(SimPlaylistController* controller);
void SimPlaylistCallbackManager_unregisterController(SimPlaylistController* controller);

// The panels that exist now, as strong references, taken under the registry's lock. Main thread.
NSArray<SimPlaylistController *> *SimPlaylistCallbackManager_controllers();

#if SIMPLAYLIST_PROBE
// The panels that exist now, for Integration/OpenPathProbe.mm. Compiled out of normal builds.
NSArray<SimPlaylistController *> *SimPlaylistCallbackManager_probeControllers();
#endif
