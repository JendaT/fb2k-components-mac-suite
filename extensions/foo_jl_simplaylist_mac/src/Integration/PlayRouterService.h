//
//  PlayRouterService.h
//  foo_simplaylist_mac
//
//  SimPlaylist's play router (p7-design 3.7, D210, D230): the component's one jl_router::Instance
//  (shared/JLPlayRouter.h), started a main-queue hop after on_init and stopped first in on_quit. Its config goes through
//  simplaylist_config's shared keys (ConfigHelper.h), so the probe's overlay and pin reach it. W12 starts it and nothing
//  more: no user path writes jl.browsing.mode yet, so outside the probe Browsing stays off, and in mode 0 the router
//  registers one configStore notify and reads the mode, and does nothing else (3.12).
//
//  In a probe build the router's start hook is a recorder, "# router_start playlist=<role|other> item=", so the sandbox
//  never starts playback through it (D230, K2). The lock's install and every property write mark router_lock and
//  router_prop, and the fork's hop the router_fork span (K11, OpenPathTimers.h).
//

#pragma once

#include "../../../../shared/JLPlayRouterCore.h"

#include <cstddef>
#include <cstdint>
#include <optional>

#if SIMPLAYLIST_PROBE
#include "../../../../shared/JLPlayRouter.h"
#endif

namespace simplaylist {

// From SimPlaylistCallbackManager::initCallbacks, main: the router's work is one hop later (D230).
void startPlayRouter();

// First in SimPlaylistCallbackManager::shutdownCallbacks, main: the lock comes off, nothing more runs (K8).
void stopPlayRouter();

// The mode as the router last applied it: false until its start hop, and in mode 0. Any thread; set on main.
bool browsingOn();

// The mode may have changed (K4): the router applies it one hop later. The configStore notify calls this; so does
// whatever writes the mode in process.
void browsingChanged();

// The role playlist p is (K15: the role's resolved owner, never the bare tag), None in mode 0 with nothing read. Main.
jl_router::Role roleOfIndex(size_t playlist);

// p's origin when it has one that reads back; none in mode 0, with nothing read. Main.
std::optional<jl_router::Origin> originOfIndex(size_t playlist);

#if SIMPLAYLIST_PROBE
// What the probe's router trial reads of the router (docs/OPEN_PATH_PROBE.md, "Router"). Main thread.
struct RouterProbeCounts {
    unsigned starts = 0;                // the start hook's calls: the recorder's lines
    size_t lastStartPlaylist = SIZE_MAX;
    size_t lastStartItem = SIZE_MAX;
    unsigned lockReached = 0;           // the lock's execute_default_action
    unsigned lockForked = 0;            // of those, how many fork
    unsigned forks = 0;                 // the fork's hops that ran
    int lastForkResult = -1;            // jl_router::Result
    uint64_t lastForkNs = 0;            // that hop's forkFromBrowser, on main
    unsigned events = 0;                // Hooks::changed: the start hop and every browsingChanged (K4)
    bool lastEventOn = false;
    unsigned lockInstalls = 0;          // router_lock with a = 1 (installed), whether or not the manager took it
    unsigned propertyWrites = 0;        // router_prop
};
RouterProbeCounts routerProbeCounts();

// The one Instance, for the trial's calls into the router and its lock.
jl_router::Instance &routerProbeInstance();
#endif

}  // namespace simplaylist
