//
//  PlaylistCallbacks.h
//  foo_simplaylist_mac
//
//  The panels, and foobar2000's playlist and playback events for them
//

#pragma once

#import <Cocoa/Cocoa.h>
#include "../fb2k_sdk.h"
#include "simplaylist/PlaylistRef.h"
#include "simplaylist/fb2k/OpenPanels.h"
#include "simplaylist/fb2k/PanelCallbacks.h"
#include "../Core/CoreNames.h"

#include <optional>

@class SimPlaylistController;

// The panels, and what core/simplaylist/fb2k/PanelCallbacks.h hears of foobar2000 for them.
class SimPlaylistCallbackManager {
public:
    static SimPlaylistCallbackManager& instance();

    void registerController(SimPlaylistController* controller);
    // Its watch goes too (setWatched).
    void unregisterController(SimPlaylistController* controller);

    // The playlist a bound panel shows (D207, p7-design 3.2), nullopt for none, in place of what it showed before. For
    // bound panels only (PanelSide::showing). Nothing new is watched once on_quit has begun. Main thread.
    void setWatched(SimPlaylistController *controller, const std::optional<simplaylist::PlaylistRef> &ref);
    // A bound panel shows this playlist now (setWatched). Main thread.
    bool isWatched(const simplaylist::PlaylistRef &ref) const;

    // The active playlist's selection: to every panel.
    void onSelectionChanged();

    // Hands every panel what the item and metadb callbacks have noted since the last flush, as one
    // change, if anything's waiting. The first note arms a hop that calls this, and every other event's
    // handlers call it before they run, so none of them reads rows the host has already changed.
    // Main thread.
    void flushPendingNow();
    // Something has been noted that no flush has taken yet: a list taken now may already hold an edit the next
    // flush will bring (SdkPlaylistHost::snapshotPatched). Main thread.
    bool changesPending() const;

    // Lifecycle - call from initquit
    void initCallbacks();
    void shutdownCallbacks();

    // Every panel stores its position and stops (called during shutdown)
    void onShutdown();

private:
    SimPlaylistCallbackManager() = default;
};

// Convenience functions
void SimPlaylistCallbackManager_registerController(SimPlaylistController* controller);
void SimPlaylistCallbackManager_unregisterController(SimPlaylistController* controller);

namespace simplaylist {
// What the manager above goes through.
JL_HIDDEN jl::simplaylist::PanelCallbacks &panelCallbacks();
// The panels that core's own controller runs. The callbacks go to them after the registered ones.
JL_HIDDEN jl::simplaylist::OpenPanels &openPanels();
}

// The panels that exist now, as strong references, taken under the registry's lock. Main thread.
NSArray<SimPlaylistController *> *SimPlaylistCallbackManager_controllers();

#if SIMPLAYLIST_PROBE
// The panels that exist now, for Integration/OpenPathProbe.mm. Compiled out of normal builds.
NSArray<SimPlaylistController *> *SimPlaylistCallbackManager_probeControllers();
#endif
