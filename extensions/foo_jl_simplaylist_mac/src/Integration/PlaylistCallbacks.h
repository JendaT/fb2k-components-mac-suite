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
    void onItemsAdded(t_size base, t_size count);
    void onItemsRemoved(t_size newCount);
    void onItemsReordered();
    // The set of playlists changed (created / removed / reordered), so every
    // raw t_size playlist index a controller holds may now point elsewhere.
    void onPlaylistSetChanged();
    void onSelectionChanged();
    void onFocusChanged(t_size from, t_size to);
    void onItemsModified();

    // Playback event dispatch
    void onPlaybackNewTrack(metadb_handle_ptr track);
    void onPlaybackStopped();

    // Queue event dispatch
    void onQueueChanged();

    // Metadb event dispatch — fires when tags are read/updated in background
    void onMetadbChanged(std::shared_ptr<metadb_handle_list> changed);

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

#if SIMPLAYLIST_PROBE
// The panels that exist now, for Integration/OpenPathProbe.mm. Compiled out of normal builds.
NSArray<SimPlaylistController *> *SimPlaylistCallbackManager_probeControllers();
#endif
