//
//  TidalSavedFiles.cpp
//

#include "tidal/fb2k/TidalSavedFiles.h"

#include "tidal/DownloadLink.h"
#include "tidal/TidalLog.h"
#include <algorithm>
#include <unordered_set>

JL_COMPONENT_BEGIN(tidal)

static constexpr t_uint32 kInBackground =
    metadb_io_v2::op_flag_background | metadb_io_v2::op_flag_delay_ui | metadb_io_v2::op_flag_no_errors;

static void complain(const std::string &message) { logError(("Library save: " + message).c_str()); }

/// An SMB share gives the mac-volume://<UUID>/ form here; a bare file:// path
/// would make a second metadb entry for the same file. Empty when the path
/// can't be converted.
static metadb_handle_ptr handleOf(const std::string &path) {
    pfc::string8 canonical;
    try {
        filesystem::g_get_canonical_path(("file://" + path).c_str(), canonical);
    } catch (...) {
        canonical.reset();
    }
    return canonical.is_empty() ? metadb_handle_ptr() : metadb::get()->handle_create(canonical.c_str(), 0);
}

// MARK: - Tags

void writeFileTags(const std::string &path, const Metadata &tags, std::function<void(TagWriteResult)> done) {
    const metadb_handle_ptr handle = handleOf(path);
    if (handle.is_empty()) {
        complain("tag write could not convert the path: " + path);
        return done({});
    }
    // The filter runs on the tag writer's thread.
    const auto wasTagged = std::make_shared<std::atomic<bool>>(false);
    const auto filter = file_info_filter::create([tags, wasTagged](trackRef, t_filestats, file_info &info) -> bool {
        bool isChanged = false;
        for (const auto &[name, value] : tags) {
            const char *const current = info.meta_get(name.c_str(), 0);
            if (current && value == current) continue;
            info.meta_set(name.c_str(), value.c_str());
            isChanged = true;
        }
        if (!isChanged) *wasTagged = true;
        return isChanged;
    });
    const auto notify = fb2k::makeCompletionNotify([done, wasTagged](unsigned status) {
        done({.isTagged = status == metadb_io_v2::update_info_success || *wasTagged, .wasTagged = *wasTagged});
    });
    metadb_handle_list list;
    list.add_item(handle);
    try {
        metadb_io_v2::get()->update_info_async(list, filter, core_api::get_main_window(), kInBackground, notify);
    } catch (const std::exception &e) {
        complain(std::string("tag write did not start: ") + e.what());
        done({});
    }
}

// MARK: - Rows

void swapPlaylistRows(const std::string &playlist, const std::vector<std::string> &rows, const std::string &path) {
    playlist_manager_v5::ptr v5;
    if (!playlist_manager_v5::tryGet(v5)) return complain("swap needs foobar2000 2.0 (playlist_manager_v5); entries left as they are");
    const t_size index = v5->find_playlist_by_guid(pfc::GUID_from_text(playlist.c_str()));
    if (index == SIZE_MAX) return logInfo(("Library save: swap skipped, the playlist is gone: " + path).c_str());

    const auto manager = playlist_manager::get();
    std::vector<t_size> found;
    const t_size count = manager->playlist_get_item_count(index);
    for (t_size i = 0; i < count; ++i) {
        const metadb_handle_ptr item = manager->playlist_get_item_handle(index, i);
        if (item.is_valid() && std::ranges::count(rows, std::string_view(item->get_path())) > 0) found.push_back(i);
    }
    if (found.empty()) return logDebug("Library save: swap found no rows left for " + path);

    const metadb_handle_ptr handle = handleOf(path);
    if (handle.is_empty()) return complain("swap could not convert the path, entries left as they are: " + path);

    // One undo point per track, before its rows change.
    manager->playlist_undo_backup(index);
    std::size_t swapped = 0;
    for (const t_size row : found) {
        if (manager->playlist_replace_item(index, row, handle)) ++swapped;
        else complain("the playlist refused to replace row " + std::to_string(row) + " with " + path);
    }
    if (swapped == 0) return;

    // A file nothing has read yet has no info: the row would show an empty
    // title until playback reads it.
    metadb_info_container::ptr info;
    if (!handle->get_info_ref(info)) {
        metadb_handle_list unread;
        unread.add_item(handle);
        metadb_io_v2::get()->load_info_async(unread, metadb_io::load_info_default, core_api::get_main_window(), kInBackground, nullptr);
    }
    logDebug("Library save: swapped " + std::to_string(swapped) + " row(s) to " + path);
}

std::vector<std::string> saveKeysOf(metadb_handle_list_cref items) {
    std::vector<std::string> keys;
    std::unordered_set<std::string> seen;
    for (t_size i = 0; i < items.get_count(); ++i) {
        if (items[i].is_empty()) continue;
        const auto key = saveKey(items[i]->get_path());
        if (key && seen.insert(*key).second) keys.push_back(*key);
    }
    return keys;
}

std::shared_ptr<const SwapContext> swapContextOf(metadb_handle_list_cref items) {
    // Every spelling counts: saveKeysOf merges spellings, and each one is a row
    // to swap.
    std::map<std::string, std::string> keyByPath;
    for (t_size i = 0; i < items.get_count(); ++i) {
        if (items[i].is_empty()) continue;
        const char *const path = items[i]->get_path();
        if (const auto key = saveKey(path)) keyByPath[path] = *key;
    }
    playlist_manager_v5::ptr v5;
    if (keyByPath.empty() || !playlist_manager_v5::tryGet(v5)) return nullptr;
    const auto manager = playlist_manager::get();
    const t_size active = manager->get_active_playlist();
    if (active == SIZE_MAX) return nullptr;

    const auto context = std::make_shared<SwapContext>();
    const t_size count = manager->playlist_get_item_count(active);
    for (t_size i = 0; i < count; ++i) {
        const metadb_handle_ptr item = manager->playlist_get_item_handle(active, i);
        if (item.is_empty()) continue;
        const auto selected = keyByPath.find(item->get_path());
        if (selected == keyByPath.end()) continue;
        auto &paths = context->pathsByKey[selected->second];
        if (std::ranges::find(paths, selected->first) == paths.end()) paths.push_back(selected->first);
    }
    if (context->pathsByKey.empty()) return nullptr;
    context->playlist = pfc::print_guid(v5->playlist_get_guid(active)).c_str();
    return context;
}

JL_COMPONENT_END
