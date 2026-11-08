//
//  PlaylistCallbacks.h
//  foo_simplaylist_mac
//
//  Callback handlers for playlist and playback events
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "../fb2k_sdk.h"

@class SimPlaylistController;

// Callback manager for controller registration
class SimPlaylistCallbackManager {
public:
    static SimPlaylistCallbackManager& instance();

    void registerController(SimPlaylistController* controller);
    void unregisterController(SimPlaylistController* controller);

    // Playlist event dispatch
    void onPlaylistSwitched();
    // The active playlist's items. Inside the host's callback, where the mask and the order are
    // good: each is noted for the next flush at once.
    void onItemsAdded(t_size base, t_size count);
    void onItemsRemoved(const bit_array &mask, t_size oldCount, t_size newCount);
    void onItemsReordered(const t_size *order, t_size count);
    void onItemsModified(const bit_array &mask);  // replaced items too
    // The set of playlists changed (created / removed / reordered). Numbers have moved, and the
    // active playlist may be another one by now.
    void onPlaylistSetChanged();
    void onSelectionChanged();
    void onFocusChanged(t_size from, t_size to);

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

    // Re-sort the library viewer's selection playlist now, if the option is on.
    // Main thread, outside playlist callbacks (the preferences page).
    void sortLibrarySelection();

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
