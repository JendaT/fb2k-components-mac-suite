//
//  LayoutCache.mm
//  foo_simplaylist_mac
//
//  See LayoutCache.h.
//

#include "LayoutCache.h"

#include "../fb2k_sdk.h"
#include "BackgroundLayoutBuilder.h"
#import "../Core/AlbumArtCache.h"
#include "../Core/ConfigHelper.h"
#include "../Core/OpenPathTimers.h"
#include "simplaylist/SchemaRunner.h"
#include "../Core/CoreNames.h"
#include "../Core/ShutdownGate.h"
#include "SDKGuard.h"

#include <algorithm>
#include <cstdint>
#include <functional>
#include <time.h>
#include <utility>
#include <vector>

namespace simplaylist {

namespace {

const char kDirectoryName[] = "simplaylist_layout";
const char kArtDirectoryName[] = "art";
const int64_t kSweepDelaySeconds = 30;

GroupCacheStore *g_store = nullptr;
art::ArtStore *g_artStore = nullptr;
uint64_t g_metadbEpoch = 1;  // main thread
SetMarks g_setMarks;         // main thread

// The profile path is a file:// URL. Anything else can't be written to, which the store handles
// by staying in memory, with one line in the console.
std::string layoutDirectory() {
    std::string path(core_api::get_profile_path());
    const std::string scheme = "file://";
    if (path.compare(0, scheme.size(), scheme) == 0) path.erase(0, scheme.size());
    return path + "/" + kDirectoryName;
}

std::vector<PlaylistRef> livePlaylists() {
    std::vector<PlaylistRef> live;
    playlist_manager_v5::ptr manager;
    if (!playlist_manager_v5::tryGet(manager)) return live;
    const t_size count = manager->get_playlist_count();
    live.reserve(count);
    for (t_size i = 0; i < count; i++) live.push_back(PlaylistRef::fromGuid(manager->playlist_get_guid(i)));
    return live;
}

// 1.6.x's group cache rows (core/simplaylist/SchemaRunner.h, sweepV1GroupCaches; p8-design 2.3, Z8): all of them, in one configStore
// transaction. A transaction that can't be opened (no store, a throw, or no scope given) deletes nothing, and the next
// session tries again.
void runV1CacheSweep() {
#if SIMPLAYLIST_PROBE
    const uint64_t beganNs = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
#endif
    V1CacheSweepIO io;
    io.listKeys = [] { return simplaylist_config::listConfigKeysChecked(kV1GroupCacheDomain); };
    io.inTransaction = [](const std::function<void()> &body) {
        fb2k::objRef scope;
        try {
            auto store = fb2k::configStore::get();
            if (store.is_valid()) scope = store->acquireTransactionScope();
        } catch (const std::exception &e) {
            FB2K_console_formatter() << "[SimPlaylist] 1.6.x group cache rows kept: no config transaction: " << e.what();
            return false;
        } catch (...) {
            FB2K_console_formatter() << "[SimPlaylist] 1.6.x group cache rows kept: no config transaction";
            return false;
        }
        if (!scope.is_valid()) return false;
        body();
        return true;  // scope goes at the return, which saves the deletes together
    };
    io.erase = [](const std::string &key) { return simplaylist_config::deleteConfigString(key.c_str()); };
    const V1CacheSweepResult result = sweepV1GroupCaches(io);
#if SIMPLAYLIST_PROBE
    const uint64_t tookUs = (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - beganNs) / NSEC_PER_USEC;
#endif
    SPL_MARK(v1_cache_sweep, result.listFailed ? -1 : (int32_t)result.listed, (int32_t)result.erased,
             (int32_t)std::min<uint64_t>(tookUs, INT32_MAX));
    if (result.matched == 0) return;
    if (result.erased == result.matched) {
        FB2K_console_formatter() << "[SimPlaylist] Removed " << (unsigned)result.erased
                                 << " group cache row(s) left by SimPlaylist 1.6.x";
    } else {
        FB2K_console_formatter() << "[SimPlaylist] Removed " << (unsigned)result.erased << " of " << (unsigned)result.matched
                                 << " group cache row(s) left by SimPlaylist 1.6.x; the next session tries the rest";
    }
}

void runOrphanSweep() {
    const std::vector<PlaylistRef> live = livePlaylists();

    AnchorSweepIO io;
    io.listKeys = [] { return simplaylist_config::listConfigKeys(kScrollAnchorDomain); };
    io.read = [](const std::string &key, std::string &out) {
        return simplaylist_config::readConfigString(key.c_str(), out);
    };
    io.erase = [](const std::string &key) { return simplaylist_config::deleteConfigString(key.c_str()); };
    const AnchorSweepResult result = sweepScrollAnchors(live, io);
    SPL_MARK(orphan_sweep, (int32_t)result.listed, (int32_t)result.erased, result.ran ? 1 : 0);
    if (result.erased > 0) {
        FB2K_console_formatter() << "[SimPlaylist] Removed " << (unsigned)result.erased
                                 << " saved position(s) of playlists that no longer exist";
    }

    runV1CacheSweep();

    layoutCacheStore().sweep(live);
    [AlbumArtCache sweepArtStore];
}

// The playlist an item event is about, by GUID; none with no GUIDs, so nothing's held by one.
std::optional<PlaylistRef> eventRef(size_t playlist) {
    playlist_manager_v5::ptr manager;
    if (!playlist_manager_v5::tryGet(manager)) return std::nullopt;
    return PlaylistRef::fromGuid(manager->playlist_get_guid(playlist));
}

// With a store.
void markRefDirty(const PlaylistRef &ref) {
    g_store->markDirty(ref);
    // A build of it reads the list as it was, so it stops, and is tried again later.
    backgroundBuilderNoteEdited(ref);
}

}  // namespace

GroupCacheStore &layoutCacheStore() {
    if (!g_store) {
        g_store = new GroupCacheStore(layoutDirectory(), GroupCacheStore::Limits{}, hostShutdownGate(),
                                      [](const std::string &line) {
                                          // A write on the store's queue failed, and whichever call on main looks
                                          // next says so: its time is the queue's.
                                          SPL_CONSOLE_ASIDE();
                                          FB2K_console_formatter() << "[SimPlaylist] " << line.c_str();
                                      });
    }
    return *g_store;
}

uint64_t metadbEpoch() {
    return g_metadbEpoch;
}

void advanceMetadbEpoch() {
    g_metadbEpoch++;
}

std::optional<GroupCacheStore::Hit> CacheLayoutStore::lookup(const PlaylistRef &ref, const std::string &specKey,
                                                             size_t itemCount, uint64_t epoch) {
    return layoutCacheStore().lookup(ref, specKey, itemCount, epoch);
}

std::optional<double> CacheLayoutStore::staleAverageGroupSize(const PlaylistRef &ref) {
    return layoutCacheStore().staleAverageGroupSize(ref);
}

void CacheLayoutStore::put(const PlaylistRef &ref, GroupLayoutPtr full, uint64_t validatedEpoch, uint64_t readMarks) {
    layoutCacheStore().put(ref, std::move(full), validatedEpoch, readMarks);
}

void CacheLayoutStore::saveIfNeeded(const PlaylistRef &ref) {
    layoutCacheStore().saveIfNeeded(ref);
}

uint64_t CacheLayoutStore::markSequence() {
    return layoutCacheStore().markSequence();
}

bool CacheLayoutStore::markedSince(const PlaylistRef &ref, uint64_t sequence) {
    return layoutCacheStore().markedSince(ref, sequence);
}

uint64_t CacheLayoutStore::metadbEpoch() {
    return simplaylist::metadbEpoch();
}

void markLayoutDirty(size_t playlist) {
    if (!g_store) return;  // and the builder, which writes through it, hasn't started
    if (const std::optional<PlaylistRef> ref = eventRef(playlist)) markRefDirty(*ref);
}

void markPlaylistItems(size_t playlist) {
    const std::optional<PlaylistRef> ref = eventRef(playlist);
    if (!ref) return;
    g_setMarks.changed(*ref);
    if (g_store) markRefDirty(*ref);
}

uint64_t playlistSetMark(const PlaylistRef &ref) {
    return g_setMarks.of(ref);
}

std::optional<uint64_t> layoutMarkSequenceIfStore() {
    if (!g_store) return std::nullopt;
    return g_store->markSequence();
}

bool layoutMarkedSince(const PlaylistRef &ref, uint64_t sequence) {
    return !g_store || g_store->markedSince(ref, sequence);
}

art::ArtStore &artStore() {
    if (!g_artStore) {
        g_artStore = new art::ArtStore(layoutDirectory() + "/" + kArtDirectoryName, art::ArtStore::Limits{}, hostShutdownGate(),
                                       [](const std::string &line) {
                                           FB2K_console_formatter() << "[SimPlaylist] " << line.c_str();
                                       });
    }
    return *g_artStore;
}

void flushLayoutCacheForQuit() {
    if (g_store) g_store->flush(0.3);
}

void scheduleOrphanSweep() {
    static bool scheduled = false;
    if (scheduled) return;
    scheduled = true;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, kSweepDelaySeconds * (int64_t)NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (hostIsShuttingDown()) return;
        // A timer's lines, in no list operation's (SPL_CONSOLE_ASIDE).
        SPL_CONSOLE_ASIDE();
        runGuarded("Orphan sweep", ^{
            runOrphanSweep();
        });
    });
}

}  // namespace simplaylist
