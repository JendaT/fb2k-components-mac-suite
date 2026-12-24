//
//  PlayRouterService.mm
//  foo_simplaylist_mac
//
//  See PlayRouterService.h. The component's only jl_router::Instance lives here (D218: one per component, in one .mm).
//

#include "PlayRouterService.h"

#include "../../../../shared/JLPlayRouter.h"
#include "simplaylist/BrowsingOffered.h"
#include "simplaylist/BrowsingPrefs.h"
#include "../Core/ConfigHelper.h"
#include "../Core/OpenPathTimers.h"
#include "simplaylist/RoleListMemo.h"
#include "../Core/RoleReads.h"
#include "../Core/SearchOrigin.h"
#include "simplaylist/SearchSession.h"
#include "../Core/CoreNames.h"
#import "../Core/SimPlaylistNotifications.h"
#include "ComponentInfo.h"
#include "LayoutCache.h"
#include "PlaylistKindsService.h"
#include "SdkPlaylistHost.h"
#if SIMPLAYLIST_PROBE
#import "OpenPathProbe.h"
#endif

#import <Foundation/Foundation.h>

#include <atomic>
#include <cstring>
#include <optional>
#include <string>
#include <utility>

namespace {

std::atomic<bool> g_browsingOn{false};
std::atomic<bool> g_routerApplied{false};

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

// W18b: the role playlists' lists known held, by the band's label check (core/simplaylist/RoleListMemo.h). Main only.
simplaylist::RoleListMemo g_heldLists;
// S50: the same for a radio, but as of the playlist's set mark (LayoutCache.h's playlistSetMark), which a sort leaves as it
// is, so a radio that was only sorted is still known (Core/RoleReads.h's heldRadio). Main only.
simplaylist::RoleListMemo g_radios;

std::optional<simplaylist::PlaylistRef> playlistRefAt(size_t playlist) {
    playlist_manager_v5::ptr manager;
    if (playlist == SIZE_MAX || !playlist_manager_v5::tryGet(manager)) return std::nullopt;
    if (playlist >= manager->get_playlist_count()) return std::nullopt;
    return simplaylist::PlaylistRef::fromGuid(manager->playlist_get_guid(playlist));
}

simplaylist::RoleList roleListOf(const jl_router::Origin &origin) {
    return simplaylist::RoleList{origin.gen, origin.count, origin.order};
}

// A playlist's origin from the property itself, whatever the mode.
std::optional<jl_router::Origin> originProperty(size_t playlist) {
    pfc::array_t<uint8_t> bytes;
    if (!playlist_manager_v2::get()->playlist_get_property(playlist, jl_router::kOriginProperty, bytes)) return std::nullopt;
    return jl_router::decodeOrigin(bytes.get_ptr(), bytes.get_size());
}

// W18b: the router has just written playlist's origin (routerMark's PropertySet). The router writes an origin only right
// after its own add of that list, in show and in fork's copy (Tests/JLPlayRouterTests.cpp holds the order: undo point,
// clear, add, origin), and the add's item events are marked by then (markLayoutDirty, in the host's callback). So the
// playlist holds the list the origin records, as of the store's sequence now: the band needn't hash it until an item
// event marks it again. The origin is read back from the property itself, not through the router, which is inside its
// own write. Only an origin that records a list whose count the playlist has; any other forgets the playlist, so a
// later origin written without its list can't pass as held.
void noteOriginWritten(size_t playlist) {
    const std::optional<simplaylist::PlaylistRef> ref = playlistRefAt(playlist);
    if (!ref) return;
    const std::optional<jl_router::Origin> origin = originProperty(playlist);
    const std::optional<uint64_t> marks = simplaylist::layoutMarkSequenceIfStore();
    const bool held = origin && origin->hasList &&
                      origin->count == (uint64_t)playlist_manager::get()->playlist_get_item_count(playlist);
    // A radio's too, so one sorted before anything asked is still known.
    if (held && SourceRelations::isRadioEntity(origin->entity)) {
        g_radios.note(*ref, roleListOf(*origin), simplaylist::playlistSetMark(*ref));
    }
    if (!held || !marks) {
        g_heldLists.forget(*ref);
        return;
    }
    g_heldLists.note(*ref, roleListOf(*origin), *marks);
}

jl_router::Role routerRole(simplaylist::PanelRole role) {
    return role == simplaylist::PanelRole::Browser ? jl_router::Role::Browser : jl_router::Role::NowPlaying;
}

// The router's marks as the probe's (OpenPathTimers.h), and in a probe build the trial's counts: from the router's hooks
// and from SimPlaylist's own Play (playFromBrowserAt), which times its fork with the same span. In every build, too, an
// origin's write feeds the band's memo (W18b, noteOriginWritten): were this hook ever made probe-only, the band would hash
// at every check again, slower but never wrong.
void routerMark(jl_router::Mark mark, int64_t a, int64_t b) {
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
            if (a == (int64_t)jl_router::Prop::Origin && b >= 0) noteOriginWritten((size_t)b);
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
}

// The router's config through SimPlaylist's shared keys (overlay and pin aware in a probe build), the switch through
// browsingModeRead (D250: 0 unless a probe sets it), its console lines under SimPlaylist's name, its marks as the probe's,
// and its changes as an event panels can hear (K4).
jl_router::Hooks makeHooks() {
    jl_router::Hooks hooks;
    hooks.readInt = [](const char *key, int64_t fallback) {
        if (key && std::strcmp(key, jl_router::kModeKey) == 0) return simplaylist::browsingModeRead();
        return simplaylist_config::getSharedConfigInt(key, fallback);
    };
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
    // In every build, not the probe's alone: the band's memo hears the router's origin writes here (W18b, routerMark).
    hooks.mark = routerMark;
    // On main, from the start hop and every browsingChanged: the cached mode, then the event role panels hear (W14).
    hooks.changed = [](bool on) {
        g_browsingOn.store(on, std::memory_order_relaxed);
        g_routerApplied.store(true, std::memory_order_relaxed);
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

// What Core/RoleReads.h reads, from the SDK and the router. In this file's anonymous namespace, so heldLabel's and
// browserEcho's instantiations with it stay here (D218).
struct SdkRoleReads {
    bool browsingOn() { return g_browsingOn.load(std::memory_order_relaxed); }
    std::optional<std::pair<size_t, size_t>> playingItem() {
        t_size playlist = SIZE_MAX, item = SIZE_MAX;
        if (!playlist_manager::get()->get_playing_item_location(&playlist, &item)) return std::nullopt;
        return std::make_pair((size_t)playlist, (size_t)item);
    }
    std::optional<size_t> find(jl_router::Role role) { return instance().router().find(role); }
    std::optional<jl_router::Origin> origin(size_t playlist) { return instance().router().origin(playlist); }
    size_t itemCount(size_t playlist) { return playlist_manager::get()->playlist_get_item_count(playlist); }
    // Every track's path and subsong, in order, as the router records a list (JLPlayRouterCore.h's trackKey).
    uint64_t orderHash(size_t playlist) {
        SPL_BEGIN(band_hash);
#if SIMPLAYLIST_PROBE
        g_probeCounts.bandHashes++;
#endif
        metadb_handle_list items;
        playlist_manager::get()->playlist_get_all_items(playlist, items);
        uint64_t order = jl_router::kOrderHashEmpty;
        for (size_t i = 0; i < items.get_count(); i++) {
            const playable_location &location = items[i]->get_location();
            const char *path = location.get_path();
            order = jl_router::orderHashAdd(order, jl_router::trackKey(path ? std::string_view(path) : std::string_view(),
                                                                       location.get_subsong()));
        }
        SPL_END(band_hash, (int32_t)items.get_count());
        return order;
    }
    // W18b: the memo above, against the layout store's marks.
    bool knownHeld(size_t playlist, const jl_router::Origin &origin) {
        const std::optional<simplaylist::PlaylistRef> ref = playlistRefAt(playlist);
        return ref && g_heldLists.holds(*ref, roleListOf(origin), [](const simplaylist::PlaylistRef &at, uint64_t sequence) {
                   return simplaylist::layoutMarkedSince(at, sequence);
               });
    }
    void noteHeld(size_t playlist, const jl_router::Origin &origin) {
        const std::optional<simplaylist::PlaylistRef> ref = playlistRefAt(playlist);
        const std::optional<uint64_t> marks = simplaylist::layoutMarkSequenceIfStore();
        if (ref && marks) g_heldLists.note(*ref, roleListOf(origin), *marks);
    }
    bool knownRadio(size_t playlist, const jl_router::Origin &origin) {
        const std::optional<simplaylist::PlaylistRef> ref = playlistRefAt(playlist);
        return ref && g_radios.holds(*ref, roleListOf(origin), [](const simplaylist::PlaylistRef &at, uint64_t mark) {
                   return simplaylist::playlistSetMark(at) != mark;
               });
    }
    void noteRadio(size_t playlist, const jl_router::Origin &origin) {
        if (const std::optional<simplaylist::PlaylistRef> ref = playlistRefAt(playlist)) {
            g_radios.note(*ref, roleListOf(origin), simplaylist::playlistSetMark(*ref));
        }
    }
    // One handle each; a metadb handle is one object per location, so equal pointers are the same track.
    bool sameTrack(size_t a, size_t b, size_t item) {
        auto manager = playlist_manager::get();
        metadb_handle_ptr first, second;
        return manager->playlist_get_item_handle(first, a, item) && manager->playlist_get_item_handle(second, b, item) &&
               first == second;
    }
};

// browserHoldsRadio's: the origin with or without the router.
struct RadioReads : SdkRoleReads {
    std::optional<jl_router::Origin> origin(size_t playlist) { return originProperty(playlist); }
};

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

bool routerApplied() {
    return g_routerApplied.load(std::memory_order_relaxed);
}

void browsingChanged() {
    instance().browsingChanged();
}

int64_t browsingModeRead() {
    std::optional<int64_t> probeValue;
    bool offered = kBrowsingOffered;
#if SIMPLAYLIST_PROBE
    int64_t pinned = 0;
    if (spl_probe::configOverlayReadInt(jl_router::kModeKey, &pinned)) probeValue = pinned;
    // N11: the negative control of --browsing-hidden, probe builds only.
    if (spl_probe::browsingOfferedByPlan()) offered = true;
#endif
    return effectiveBrowsingMode(probeValue, offered, [] {
        return simplaylist_config::getSharedConfigInt(jl_router::kModeKey, 0);
    });
}

bool storeBrowsingMode(int64_t mode) {
    const bool confirmed = simplaylist_config::setSharedConfigIntConfirmed(jl_router::kModeKey, mode);
    browsingChanged();
    return confirmed;
}

jl_router::Role roleOfIndex(size_t playlist) {
    if (!browsingOn()) return jl_router::Role::None;
    return instance().router().roleOf(playlist);
}

std::optional<jl_router::Origin> originOfIndex(size_t playlist) {
    if (!browsingOn()) return std::nullopt;
    return instance().router().origin(playlist);
}

PlaylistRole playlistRoleOfIndex(size_t playlist) {
    switch (roleOfIndex(playlist)) {
        case jl_router::Role::Browser: return PlaylistRole::Browser;
        case jl_router::Role::NowPlaying: return PlaylistRole::NowPlaying;
        case jl_router::Role::None: break;
    }
    return PlaylistRole::None;
}

bool playFromBrowserAt(size_t browser, size_t item) {
    if (!browsingOn()) return false;
    auto &router = instance().router();
    if (router.roleOf(browser) != jl_router::Role::Browser) return false;
    auto manager = playlist_manager::get();
    if (item >= manager->playlist_get_item_count(browser)) return false;
    // What the lock's execute_default_action reads (JLPlayRouter.h, Instance::defaultAction): the tracks and the origin as
    // they are now. Then the fork at once, where the lock's waits a hop.
    metadb_handle_list snapshot;
    manager->playlist_get_all_items(browser, snapshot);
    const jl_router::Origin origin = router.origin(browser).value_or(jl_router::Origin());
    routerMark(jl_router::Mark::ForkBegin, (int64_t)item, 0);
    const jl_router::Result result = router.forkFromBrowser(snapshot, item, origin);
#if SIMPLAYLIST_PROBE
    g_probeCounts.directPlays++;
#endif
    routerMark(jl_router::Mark::ForkEnd, (int64_t)result, (int64_t)item);
    return result == jl_router::Result::Done;
}

bool queueTracksAt(size_t playlist, const std::vector<size_t> &positions) {
    if (!browsingOn()) return false;
    auto manager = playlist_manager::get();
    if (playlist >= manager->get_playlist_count()) return false;
    const size_t count = manager->playlist_get_item_count(playlist);
    metadb_handle_list tracks;
    for (size_t position : positions) {
        metadb_handle_ptr handle;
        if (position < count && manager->playlist_get_item_handle(handle, playlist, position)) tracks.add_item(handle);
    }
    return instance().router().addToQueue(tracks) == jl_router::Result::Done;
}

bool showTracksAt(size_t playlist, const std::vector<size_t> &positions) {
    if (!browsingOn()) return false;
    auto manager = playlist_manager::get();
    if (playlist >= manager->get_playlist_count()) return false;
    auto &router = instance().router();
    // K15: never from the Browser itself, which the router would clear before adding its own tracks back.
    if (router.roleOf(playlist) == jl_router::Role::Browser) return false;
    const size_t count = manager->playlist_get_item_count(playlist);
    metadb_handle_list tracks;
    for (size_t position : positions) {
        metadb_handle_ptr handle;
        if (position < count && manager->playlist_get_item_handle(handle, playlist, position)) tracks.add_item(handle);
    }
    if (tracks.get_count() == 0) return false;
    pfc::string8 name;
    manager->playlist_get_name(playlist, name);
    jl_router::Origin origin;
    origin.source = JL_COMPONENT_FILE;
    origin.kind = "playlist";
    origin.label = name.c_str();
    const jl_router::Result result = router.show(tracks, origin);
#if SIMPLAYLIST_PROBE
    g_probeCounts.shows++;
    g_probeCounts.lastShowResult = (int)result;
#endif
    return result == jl_router::Result::Done;
}

namespace {

jl_router::Origin foundOrigin(const FoundShow &show) {
    return SearchSession::searchOrigin(JL_COMPONENT_FILE, show.label, show.query, show.entity, show.containerKind,
                                       show.containerId);
}

}  // namespace

TrackSet trackSetOf(metadb_handle_list_cref tracks) {
    TrackSet set;
    for (size_t i = 0; i < tracks.get_count(); i++) {
        const playable_location &location = tracks[i]->get_location();
        const char *path = location.get_path();
        set.add(jl_router::trackKey(path ? std::string_view(path) : std::string_view(), location.get_subsong()));
    }
    return set;
}

namespace {

// What holdsShow reads, of the Browser the router finds. In the anonymous namespace, so its instantiation stays here (D218).
struct SdkHoldReads {
    const std::optional<size_t> browser = instance().router().find(jl_router::Role::Browser);

    std::optional<uint64_t> generation() {
        const std::optional<jl_router::Origin> origin = browser ? instance().router().origin(*browser) : std::nullopt;
        return origin ? std::optional<uint64_t>(origin->gen) : std::nullopt;
    }
    uint64_t setMark() {
        const std::optional<PlaylistRef> ref = playlistRefAt(*browser);
        return ref ? playlistSetMark(*ref) : 0;
    }
    uint64_t count() { return playlist_manager::get()->playlist_get_item_count(*browser); }
    uint64_t setHash() {
#if SIMPLAYLIST_PROBE
        g_probeCounts.holdHashes++;
#endif
        metadb_handle_list items;
        playlist_manager::get()->playlist_get_all_items(*browser, items);
        return trackSetOf(items).hash;
    }
};

}  // namespace

bool browserHoldsShow(ShowHold &hold) {
    if (!browsingOn()) return false;
    SdkHoldReads reads;
    return holdsShow(hold, reads);
}

BrowserContent browserContent() {
    SdkHoldReads reads;
    return reads.browser ? BrowserContent{reads.generation(), reads.setMark()} : BrowserContent{};
}

bool showFound(metadb_handle_list_cref tracks, const FoundShow &show, const TrackSet *set,
               std::optional<ShowHold> &hold) {
    if (!browsingOn() || tracks.get_count() == 0) return false;
    metadb_handle_list items(tracks);
#if SIMPLAYLIST_PROBE
    g_probeCounts.lastShowAtNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
#endif
    const jl_router::Result result = instance().router().show(items, foundOrigin(show));
#if SIMPLAYLIST_PROBE
    g_probeCounts.lastShowNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - g_probeCounts.lastShowAtNs;
    g_probeCounts.shows++;
    g_probeCounts.lastShowResult = (int)result;
#endif
    if (result != jl_router::Result::Done) return false;
    std::optional<uint64_t> setHash;
    if (set) {
        setHash = set->hash;
    } else if (tracks.get_count() <= kInlineSetTracks) {
        setHash = trackSetOf(tracks).hash;
    }
    SdkHoldReads reads;
    const std::optional<uint64_t> generation = reads.generation();
    hold = generation ? showHoldOf(*generation, reads.count(), tracks.get_count(), setHash, reads.setMark())
                      : std::nullopt;
    return true;
}

bool playFound(metadb_handle_list_cref tracks, size_t start, const FoundShow &show, bool single) {
    if (!browsingOn() || start >= tracks.get_count()) return false;
    metadb_handle_list items(tracks);
    const jl_router::Origin origin = foundOrigin(show);
    routerMark(jl_router::Mark::ForkBegin, (int64_t)start, 0);
    const jl_router::Result result =
        instance().router().play(items, start, origin, single ? jl_router::Context::Single : jl_router::Context::List);
#if SIMPLAYLIST_PROBE
    g_probeCounts.foundPlays++;
#endif
    routerMark(jl_router::Mark::ForkEnd, (int64_t)result, (int64_t)start);
    return result == jl_router::Result::Done;
}

bool queueFound(metadb_handle_list_cref tracks) {
    if (!browsingOn() || tracks.get_count() == 0) return false;
    metadb_handle_list items(tracks);
    const jl_router::Result result = instance().router().addToQueue(items);
#if SIMPLAYLIST_PROBE
    if (result == jl_router::Result::Done) g_probeCounts.foundQueues++;
#endif
    return result == jl_router::Result::Done;
}

std::optional<size_t> findRole(PanelRole role) {
    if (!browsingOn()) return std::nullopt;
    return instance().router().find(routerRole(role));
}

std::optional<size_t> ensureRole(PanelRole role, RoleEnsure why) {
    if (!browsingOn()) return std::nullopt;
    const jl_router::CreateWhy createWhy =
        why == RoleEnsure::UserAsked ? jl_router::CreateWhy::UserAsked : jl_router::CreateWhy::PanelOpen;
    return instance().router().ensure(routerRole(role), createWhy);
}

bool roleOwnerRecorded(PanelRole role) {
    if (!browsingOn()) return false;
    return simplaylist_config::getSharedConfigGuid(jl_router::ownerKey(routerRole(role))).has_value();
}

std::string heldOriginLabel(size_t playlist) {
    SdkRoleReads reads;
    return heldLabel(reads, playlist);
}

bool browserHoldsRadio() {
#if SIMPLAYLIST_PROBE
    notePlaylistKindsOwnerRead();
#endif
    const std::optional<GUID> owner = simplaylist_config::getSharedConfigGuid(jl_router::kOwnerBrowserKey);
    const size_t playlist = owner ? SdkPlaylistHost().indexOf(PlaylistRef::fromGuid(*owner)) : SIZE_MAX;
    if (playlist == SIZE_MAX) return false;
    RadioReads reads;
    return !heldRadio(reads, playlist).empty();
}

std::optional<size_t> browserEchoAt(size_t playlist) {
    SdkRoleReads reads;
    return browserEcho(reads, playlist);
}

std::optional<size_t> saveRolePlaylistAt(size_t playlist, const std::string &name) {
    if (!browsingOn() || name.empty()) return std::nullopt;
    auto &router = instance().router();
    if (router.roleOf(playlist) == jl_router::Role::None) return std::nullopt;
    // Now Playing's too: a play from the Browser takes its origin along.
    SdkRoleReads reads;
    const std::string_view kind = SearchSession::savedRadioKind(heldRadio(reads, playlist));
    const std::optional<size_t> saved = router.save(playlist, name);
    const std::optional<PlaylistRef> ref = saved && !kind.empty() ? playlistRefAt(*saved) : std::nullopt;
    if (ref) markSavedRadio(*ref, kind);
    return saved;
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
