//
//  PlayRouterService.mm
//  foo_simplaylist_mac
//
//  See PlayRouterService.h. The component's only jl_router::Instance lives here (D218: one per component, in one .mm).
//

#include "PlayRouterService.h"

#include "../../../../shared/JLPlayRouter.h"
#include "../Core/ConfigHelper.h"
#include "../Core/OpenPathTimers.h"
#import "../Core/SimPlaylistNotifications.h"
#if SIMPLAYLIST_PROBE
#import "OpenPathProbe.h"
#endif

#import <Foundation/Foundation.h>

#include <atomic>
#include <string>

namespace {

std::atomic<bool> g_browsingOn{false};

#if SIMPLAYLIST_PROBE
simplaylist::RouterProbeCounts g_probeCounts;
uint64_t g_forkBeganNs = 0;

const char *roleWord(jl_router::Role role) {
    switch (role) {
        case jl_router::Role::Browser: return "browser";
        case jl_router::Role::NowPlaying: return "nowplaying";
        case jl_router::Role::None: break;
    }
    return "other";
}
#endif

jl_router::Instance &instance();

// The router's config through SimPlaylist's shared keys (overlay and pin aware in a probe build), its console lines under
// SimPlaylist's name, its marks as the probe's, and its changes as an event panels can hear (K4).
jl_router::Hooks makeHooks() {
    jl_router::Hooks hooks;
    hooks.readInt = [](const char *key, int64_t fallback) { return simplaylist_config::getSharedConfigInt(key, fallback); };
    hooks.readGuid = [](const char *key) -> std::optional<jl_router::Id> {
        const std::optional<GUID> guid = simplaylist_config::getSharedConfigGuid(key);
        if (!guid) return std::nullopt;
        return jl_router::idOfGuid(*guid);
    };
    hooks.writeGuid = [](const char *key, const jl_router::Id &id) {
        simplaylist_config::setSharedConfigGuid(key, jl_router::guidOfId(id));
    };
    hooks.readString = [](const char *key) { return simplaylist_config::getSharedConfigString(key, ""); };
    hooks.writeString = [](const char *key, std::string_view value) {
        simplaylist_config::setSharedConfigString(key, std::string(value).c_str());
    };
#if SIMPLAYLIST_PROBE
    // D230, K2: in every probe build a Play the router makes is written down, never started.
    hooks.start = [](size_t playlist, size_t item) {
        g_probeCounts.starts++;
        g_probeCounts.lastStartPlaylist = playlist;
        g_probeCounts.lastStartItem = item;
        const char *role = roleWord(instance().router().roleOf(playlist));
        spl_probe::noteRecorded("router_start", std::string("playlist=") + role + " item=" + std::to_string(item));
    };
#endif
    hooks.log = [](const std::string &line) { FB2K_console_formatter() << "[SimPlaylist] " << line.c_str(); };
    hooks.mark = [](jl_router::Mark mark, int64_t a, int64_t b) {
        switch (mark) {
            case jl_router::Mark::LockInstalled:
                SPL_MARK(router_lock, 1, (int32_t)a, (int32_t)b);
#if SIMPLAYLIST_PROBE
                g_probeCounts.lockInstalls++;
#endif
                break;
            case jl_router::Mark::LockUninstalled:
                SPL_MARK(router_lock, 2, (int32_t)a, (int32_t)b);
                break;
            case jl_router::Mark::PropertySet:
                SPL_MARK(router_prop, (int32_t)a, (int32_t)b);
#if SIMPLAYLIST_PROBE
                g_probeCounts.propertyWrites++;
#endif
                break;
            case jl_router::Mark::LockReached:
#if SIMPLAYLIST_PROBE
                g_probeCounts.lockReached++;
                if (b == 1) g_probeCounts.lockForked++;
#endif
                break;
            case jl_router::Mark::ForkBegin:
                SPL_BEGIN(router_fork);
#if SIMPLAYLIST_PROBE
                g_forkBeganNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
#endif
                break;
            case jl_router::Mark::ForkEnd:
                SPL_END(router_fork, (int32_t)a, (int32_t)b);
#if SIMPLAYLIST_PROBE
                g_probeCounts.forks++;
                g_probeCounts.lastForkResult = (int)a;
                g_probeCounts.lastForkNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - g_forkBeganNs;
#endif
                break;
        }
        (void)a;
        (void)b;
    };
    // On main, from the start hop and every browsingChanged: the cached mode, then the event role panels hear (W14).
    hooks.changed = [](bool on) {
        g_browsingOn.store(on, std::memory_order_relaxed);
#if SIMPLAYLIST_PROBE
        g_probeCounts.events++;
        g_probeCounts.lastEventOn = on;
#endif
        [[NSNotificationCenter defaultCenter] postNotificationName:SimPlaylistBrowsingChangedNotification object:nil];
    };
    return hooks;
}

// Made at first use and never destroyed: a hop or a lock can still ask after on_quit, and the Instance's own flag answers
// then (K8).
jl_router::Instance &instance() {
    static jl_router::Instance *router = new jl_router::Instance(makeHooks());
    return *router;
}

}  // namespace

namespace simplaylist {

void startPlayRouter() {
    instance().start();
}

void stopPlayRouter() {
    instance().stop();
    g_browsingOn.store(false, std::memory_order_relaxed);
}

bool browsingOn() {
    return g_browsingOn.load(std::memory_order_relaxed);
}

void browsingChanged() {
    instance().browsingChanged();
}

jl_router::Role roleOfIndex(size_t playlist) {
    if (!browsingOn()) return jl_router::Role::None;
    return instance().router().roleOf(playlist);
}

std::optional<jl_router::Origin> originOfIndex(size_t playlist) {
    if (!browsingOn()) return std::nullopt;
    return instance().router().origin(playlist);
}

#if SIMPLAYLIST_PROBE
RouterProbeCounts routerProbeCounts() {
    return g_probeCounts;
}

jl_router::Instance &routerProbeInstance() {
    return instance();
}
#endif

}  // namespace simplaylist
