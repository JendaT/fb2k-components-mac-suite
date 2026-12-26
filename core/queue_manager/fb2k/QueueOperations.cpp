//
//  QueueOperations.cpp
//  foo_jl_queue_manager
//
//  Wrapper for SDK queue operations
//

#include "queue_manager/fb2k/QueueOperations.h"
#include "queue_manager/QueueConfig.h"
#include "queue_manager/QueueFormatting.h"
#include "queue_manager/QueueReorderPlanner.h"
#include <unordered_map>

JL_COMPONENT_BEGIN(queue_manager)
namespace queue_ops {

namespace {

// Never destroyed: exit() comes after foobar2000 has shut down. releaseScripts empties it before that.
std::unordered_map<std::string, titleformat_object::ptr>& compiledScripts() {
    static auto& cache = *new std::unordered_map<std::string, titleformat_object::ptr>;
    return cache;
}

bool g_released = false;

} // namespace

titleformat_object::ptr getCompiledScript(const char* formatString) {
    // Main-thread only (see header) and unbounded — acceptable while callers
    // use a small fixed set of patterns; revisit if patterns become
    // user-configurable.
    auto& cache = compiledScripts();

    std::string key(formatString);
    auto it = cache.find(key);
    if (it != cache.end()) {
        return it->second;
    }

    titleformat_object::ptr script;
    titleformat_compiler::get()->compile_safe(script, formatString);
    if (!g_released) cache[key] = script;
    return script;
}

void releaseScripts() {
    g_released = true;
    compiledScripts().clear();
}

size_t getCount() {
    auto pm = playlist_manager::get();
    return pm->queue_get_count();
}

void getContents(pfc::list_base_t<t_playback_queue_item>& out) {
    auto pm = playlist_manager::get();
    pm->queue_get_contents(out);
}

std::vector<t_playback_queue_item> getContentsVector() {
    pfc::list_t<t_playback_queue_item> list;
    getContents(list);

    const size_t count = list.get_count();
    std::vector<t_playback_queue_item> result;
    result.reserve(count);
    for (size_t i = 0; i < count; i++) {
        result.push_back(list[i]);
    }
    return result;
}

void removeItems(const std::vector<size_t>& indices) {
    if (indices.empty()) return;

    auto pm = playlist_manager::get();
    size_t count = pm->queue_get_count();

    // Create bit_array mask
    pfc::bit_array_bittable mask(count);
    for (size_t idx : indices) {
        if (idx < count) {
            mask.set(idx, true);
        }
    }

    pm->queue_remove_mask(mask);
}

void removeItem(size_t index) {
    removeItems({index});
}

void clear() {
    auto pm = playlist_manager::get();
    pm->queue_flush();
}

void addItemFromPlaylist(size_t playlist, size_t item) {
    auto pm = playlist_manager::get();
    pm->queue_add_item_playlist(playlist, item);
}

void addOrphanItem(metadb_handle_ptr handle) {
    auto pm = playlist_manager::get();
    pm->queue_add_item(handle);
}

// Re-add a previously captured queue entry after a flush
static void readdItem(const t_playback_queue_item& item) {
    if (!isOrphanItem(item) && isItemValid(item)) {
        addItemFromPlaylist(item.m_playlist, item.m_item);
    } else {
        // Playlist reference stale (or item was always an orphan):
        // keep the track in the queue via its handle
        addOrphanItem(item.m_handle);
    }
}

void rebuildInOrder(const std::vector<t_playback_queue_item>& contents,
                    const std::vector<size_t>& order) {
    clear();
    for (size_t oldIndex : order) {
        if (oldIndex >= contents.size()) continue;
        readdItem(contents[oldIndex]);
    }
}

// add(i) appends the i-th of insertCount new items.
template <typename Add>
static void insertItems(const std::vector<t_playback_queue_item>& contents,
                        size_t destRow,
                        size_t insertCount,
                        const Add& add) {
    if (insertCount == 0) return;

    if (destRow >= contents.size()) {
        for (size_t i = 0; i < insertCount; i++) add(i);
        return;
    }

    clear();
    for (const auto& slot : planInsert(contents.size(), insertCount, destRow)) {
        if (slot.inserted) {
            add(slot.index);
        } else {
            readdItem(contents[slot.index]);
        }
    }
}

void insertFromPlaylist(const std::vector<t_playback_queue_item>& contents,
                        size_t destRow,
                        size_t playlist,
                        const std::vector<size_t>& playlistItems) {
    insertItems(contents, destRow, playlistItems.size(),
                [&](size_t i) { addItemFromPlaylist(playlist, playlistItems[i]); });
}

void insertHandles(const std::vector<t_playback_queue_item>& contents,
                   size_t destRow,
                   const std::vector<metadb_handle_ptr>& handles) {
    insertItems(contents, destRow, handles.size(),
                [&](size_t i) { addOrphanItem(handles[i]); });
}

std::vector<SavedEntry> captureForPersistence() {
    std::vector<SavedEntry> result;
    for (const auto& item : getContentsVector()) {
        if (!item.m_handle.is_valid()) continue;
        SavedEntry e;
        e.path = item.m_handle->get_path();
        e.subsong = item.m_handle->get_subsong_index();
        if (!isOrphanItem(item)) {
            e.playlist = item.m_playlist;
            e.item = item.m_item;
        }
        result.push_back(std::move(e));
    }
    return result;
}

size_t restoreFromPersistence(const std::vector<SavedEntry>& entries) {
    auto db = metadb::get();
    size_t added = 0;
    for (const auto& e : entries) {
        metadb_handle_ptr handle = db->handle_create(e.path.c_str(), e.subsong);
        if (!handle.is_valid()) continue;

        t_playback_queue_item probe;
        probe.m_handle = handle;
        probe.m_playlist = e.playlist == kNoPlaylist
            ? kOrphanPlaylistIndex : e.playlist;
        probe.m_item = e.item;

        if (!isOrphanItem(probe) && isItemValid(probe)) {
            addItemFromPlaylist(probe.m_playlist, probe.m_item);
        } else {
            // Playlist changed or entry was an orphan: keep the track anyway
            addOrphanItem(handle);
        }
        added++;
    }
    return added;
}

size_t playlistCount() {
    return playlist_manager::get()->get_playlist_count();
}

size_t activePlaylist() {
    return playlist_manager::get()->get_active_playlist();
}

size_t playlistItemCount(size_t playlist) {
    return playlist_manager::get()->playlist_get_item_count(playlist);
}

bool isItemValid(const t_playback_queue_item& item) {
    // Orphan items are always "valid" (no playlist reference to check)
    if (isOrphanItem(item)) {
        return true;
    }

    auto pm = playlist_manager::get();

    // Check playlist exists
    if (item.m_playlist >= pm->get_playlist_count()) {
        return false;
    }

    // Check item index valid
    if (item.m_item >= pm->playlist_get_item_count(item.m_playlist)) {
        return false;
    }

    // Check handle matches
    metadb_handle_ptr check;
    if (!pm->playlist_get_item_handle(check, item.m_playlist, item.m_item)) {
        return false;
    }
    return check == item.m_handle;
}

bool isOrphanItem(const t_playback_queue_item& item) {
    // Orphan items have m_playlist set to ~0 (SIZE_MAX)
    return item.m_playlist == kOrphanPlaylistIndex;
}

void playQueueFront() {
    // "next" takes the queue head first (the queue overrides playback
    // order), whether playback is running or stopped
    playback_control::get()->start(playback_control::track_command_next);
}

pfc::string8 formatItem(const t_playback_queue_item& item, const char* formatString) {
    pfc::string8 result;

    if (!item.m_handle.is_valid()) {
        result = "[Invalid]";
        return result;
    }

    try {
        titleformat_object::ptr script = getCompiledScript(formatString);
        item.m_handle->format_title(nullptr, result, script, nullptr);
    } catch (const std::exception& e) {
        pfc::string8 msg;
        msg << "[Queue Manager] Title format error: " << e.what();
        console::error(msg);
        result = "[Error]";
    } catch (...) {
        console::error("[Queue Manager] Unknown title format error");
        result = "[Error]";
    }

    return result;
}

pfc::string8 formatDuration(const t_playback_queue_item& item) {
    pfc::string8 result;

    if (!item.m_handle.is_valid()) {
        result = "--:--";
        return result;
    }

    result = formatDurationSeconds(item.m_handle->get_length()).c_str();
    return result;
}

} // namespace queue_ops
JL_COMPONENT_END
