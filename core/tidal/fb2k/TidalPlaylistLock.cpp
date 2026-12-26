//
//  TidalPlaylistLock.cpp
//
//  Playlist lock for TIDAL-synced playlists.
//  Blocks rename and delete operations while allowing track manipulation.
//

#include "tidal/fb2k/TidalPlaylistLock.h"

#include "tidal/TidalLog.h"
#include <map>
#include <mutex>

JL_COMPONENT_BEGIN(tidal)

static const char* kLockName = "TIDAL Sync";

struct InstalledLock {
    service_ptr_t<playlist_lock> lock;
    t_size playlistIndex;
};

// Installed locks, so we can remove them. Keyed by the lock: while playlists
// shift, foobar2000 tells one lock at a time its new index, and until the
// next one is told both have the same.
static std::map<const playlist_lock*, InstalledLock> g_installedLocks;
static std::mutex g_locksMutex;

// Call with g_locksMutex held.
static std::map<const playlist_lock*, InstalledLock>::iterator findInstalledLock(t_size playlistIndex) {
    auto it = g_installedLocks.begin();
    while (it != g_installedLocks.end() && it->second.playlistIndex != playlistIndex) ++it;
    return it;
}

// MARK: playlist_lock implementation

bool TidalPlaylistLock::query_items_add(t_size, const pfc::list_base_const_t<metadb_handle_ptr>&,
                                        const bit_array&) {
    return true;  // Allow adding tracks
}

bool TidalPlaylistLock::query_items_reorder(const t_size*, t_size) {
    return true;  // Allow reordering
}

bool TidalPlaylistLock::query_items_remove(const bit_array&, bool) {
    return true;  // Allow removing tracks
}

bool TidalPlaylistLock::query_item_replace(t_size, const metadb_handle_ptr&,
                                           const metadb_handle_ptr&) {
    return true;  // Allow replacing items
}

bool TidalPlaylistLock::query_playlist_rename(const char*, t_size) {
    return false;  // Block renaming
}

bool TidalPlaylistLock::query_playlist_remove() {
    return false;  // Block deletion
}

bool TidalPlaylistLock::execute_default_action(t_size) {
    return false;  // Fall through to default (start playback)
}

void TidalPlaylistLock::on_playlist_index_change(t_size p_new_index) {
    std::lock_guard<std::mutex> guard(g_locksMutex);
    auto it = g_installedLocks.find(this);
    if (it != g_installedLocks.end()) it->second.playlistIndex = p_new_index;
}

void TidalPlaylistLock::on_playlist_remove() {
    std::lock_guard<std::mutex> guard(g_locksMutex);
    g_installedLocks.erase(this);
}

void TidalPlaylistLock::get_lock_name(pfc::string_base& p_out) {
    p_out = kLockName;
}

void TidalPlaylistLock::show_ui() {
    // No dedicated UI for this lock
}

t_uint32 TidalPlaylistLock::get_filter_mask() {
    return filter_rename | filter_remove_playlist;
}

// MARK: Lock management

bool installSyncLock(t_size playlistIndex) {
    auto pm = playlist_manager::get();
    if (pm->playlist_lock_is_present(playlistIndex)) {
        return false;
    }

    service_ptr_t<playlist_lock> lock = fb2k::service_new<TidalPlaylistLock>();
    if (pm->playlist_lock_install(playlistIndex, lock)) {
        std::lock_guard<std::mutex> guard(g_locksMutex);
        g_installedLocks[lock.get_ptr()] = InstalledLock{lock, playlistIndex};
        logDebug("Installed TIDAL sync lock on playlist");
        return true;
    }
    return false;
}

bool removeSyncLock(t_size playlistIndex) {
    std::lock_guard<std::mutex> guard(g_locksMutex);
    auto it = findInstalledLock(playlistIndex);
    if (it == g_installedLocks.end()) {
        return false;
    }

    auto pm = playlist_manager::get();
    if (pm->playlist_lock_uninstall(playlistIndex, it->second.lock)) {
        g_installedLocks.erase(it);
        logDebug("Removed TIDAL sync lock from playlist");
        return true;
    }
    return false;
}

bool hasSyncLock(t_size playlistIndex) {
    std::lock_guard<std::mutex> guard(g_locksMutex);
    return findInstalledLock(playlistIndex) != g_installedLocks.end();
}

void forgetSyncLocks() {
    std::map<const playlist_lock*, InstalledLock> locks;  // released once the mutex is free
    std::lock_guard<std::mutex> guard(g_locksMutex);
    locks.swap(g_installedLocks);
}

JL_COMPONENT_END
