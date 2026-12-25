//
//  TidalPlaylistHost.cpp
//

#include "tidal/fb2k/TidalPlaylistHost.h"

#include <SDK/foobar2000.h>
#include "tidal/TidalLog.h"
#include "tidal/URLUtils.h"
#include "tidal/fb2k/TidalPlaylistLock.h"
#include "tidal/fb2k/TidalSources.h"

JL_COMPONENT_BEGIN(tidal)

namespace {

/// A playlist across a wait, in which others may come and go.
struct PlaylistIdentity {
    GUID guid = pfc::guid_null;
    t_size index = SIZE_MAX;  // for a host without playlist GUIDs

    /// SIZE_MAX when the playlist is gone.
    t_size find() const {
        playlist_manager_v5::ptr v5;
        const t_size found = guid != pfc::guid_null && playlist_manager_v5::tryGet(v5) ? v5->find_playlist_by_guid(guid) : index;
        return found < playlist_manager::get()->get_playlist_count() ? found : SIZE_MAX;
    }
};

GUID guidOf(t_size index) {
    playlist_manager_v5::ptr v5;
    return playlist_manager_v5::tryGet(v5) ? v5->playlist_get_guid(index) : pfc::guid_null;
}

metadb_handle_list handlesOf(t_size index) {
    metadb_handle_list all;
    playlist_manager::get()->playlist_get_all_items(index, all);
    return all;
}

PlaylistRow rowOf(const metadb_handle_ptr &handle) {
    PlaylistRow row{.path = handle->get_path()};
    // Of a TIDAL track the id is all that is asked for.
    if (const auto parsed = parseUrl(row.path); parsed && parsed->type == ContentType::Track) return row;
    metadb_info_container::ptr info;
    if (!handle->get_info_ref(info)) return row;
    const auto tag = [&](const char *name) {
        const char *const value = info->info().meta_get(name, 0);
        return std::string(value ? value : "");
    };
    row.hasInfo = true;
    row.trackIdTag = tag("TIDAL_TRACK_ID");
    row.isrcTag = tag("ISRC");
    return row;
}

std::vector<PlaylistRow> rowsOf(const metadb_handle_list &handles) {
    std::vector<PlaylistRow> rows;
    rows.reserve(handles.get_count());
    for (t_size i = 0; i < handles.get_count(); ++i) rows.push_back(rowOf(handles[i]));
    return rows;
}

class ImportNotify : public process_locations_notify {
public:
    PlaylistIdentity playlist;
    std::vector<std::string> paths;
    std::optional<TextMap> replacing;
    PlaylistHost::Imported done;

    void on_completion(metadb_handle_list_cref items) override { done(place(items)); }
    void on_aborted() override {
        logError("Sync import aborted");
        done(false);
    }

private:
    bool place(metadb_handle_list_cref items) {
        if (items.get_count() == 0) {
            logError("Sync import: no items resolved from the requested locations");
            return false;
        }
        const t_size index = playlist.find();
        if (index == SIZE_MAX) {
            logError("Sync import: target playlist no longer exists, tracks dropped");
            return false;
        }
        if (replacing) return replaceRows(index, items);
        const auto manager = playlist_manager::get();
        manager->playlist_undo_backup(index);
        manager->playlist_insert_items(index, SIZE_MAX, items, pfc::bit_array_false());
        return true;
    }

    bool replaceRows(t_size index, metadb_handle_list_cref items) {
        const metadb_handle_list current = handlesOf(index);
        std::vector<std::string> arrived;
        for (t_size i = 0; i < items.get_count(); ++i) arrived.emplace_back(items[i]->get_path());
        const auto kept = rowsToKeep(rowsOf(current), arrived, paths, *replacing);
        if (!kept) {
            logError(("Sync import: " + std::to_string(arrived.size()) + " of " + std::to_string(paths.size()) +
                      " tracks arrived, not all the playlist has; left as it is")
                         .c_str());
            return false;
        }
        // TIDAL's order, with each file that stands for a track in its place.
        metadb_handle_list rows;
        std::size_t keptCount = 0;
        for (t_size i = 0; i < items.get_count(); ++i) {
            const auto row = (*kept)[i];
            rows.add_item(row ? current[*row] : items[i]);
            if (row) ++keptCount;
        }
        if (keptCount > 0) {
            logInfo(("Sync import: kept " + std::to_string(keptCount) + " local file(s) in place of their TIDAL entries").c_str());
        }

        const auto manager = playlist_manager::get();
        manager->playlist_undo_backup(index);
        manager->playlist_clear(index);
        if (manager->playlist_get_item_count(index) > 0) {
            // Another component's lock: inserting would double the tracks.
            logError("Sync import: the playlist is locked against removing tracks; left as it is");
            return false;
        }
        manager->playlist_insert_items(index, SIZE_MAX, rows, pfc::bit_array_false());
        return true;
    }
};

class SdkPlaylistHost final : public PlaylistHost {
public:
    std::vector<LocalPlaylist> playlists() override {
        std::vector<LocalPlaylist> out;
        const auto manager = playlist_manager::get();
        const t_size count = manager->get_playlist_count();
        for (t_size i = 0; i < count; ++i) {
            out.push_back({.index = i, .guid = guid(i), .name = name(i), .itemCount = static_cast<std::int64_t>(manager->playlist_get_item_count(i))});
        }
        return out;
    }
    std::vector<PlaylistRow> rows(std::size_t index) override { return rowsOf(handlesOf(index)); }
    std::size_t rowCount(std::size_t index) override { return playlist_manager::get()->playlist_get_item_count(index); }
    std::string name(std::size_t index) override {
        pfc::string8 name;
        playlist_manager::get()->playlist_get_name(index, name);
        return textFromHost(name);
    }
    std::optional<std::string> guid(std::size_t index) override { return playlistGuid(pfc::print_guid(guidOf(index)).c_str()); }
    std::optional<std::size_t> findGuid(const std::string &guid) override {
        const GUID parsed = pfc::GUID_from_text(guid.c_str());
        return parsed == pfc::guid_null ? std::nullopt : found(PlaylistIdentity{.guid = parsed}.find());
    }
    std::optional<std::size_t> findName(std::string_view wanted, std::optional<std::size_t> except) override {
        // Not playlist_manager::find_playlist, which ignores case and could
        // answer with a playlist the plan didn't mean.
        const t_size count = playlist_manager::get()->get_playlist_count();
        for (t_size i = 0; i < count; ++i) {
            if (i != except && name(i) == wanted) return i;
        }
        return std::nullopt;
    }

    std::optional<std::size_t> create(const std::string &name) override {
        return found(playlist_manager::get()->create_playlist(name.c_str(), name.size(), SIZE_MAX));
    }
    bool remove(std::size_t index) override {
        removeSyncLock(index);
        return playlist_manager::get()->remove_playlist(index);
    }
    bool rename(std::size_t index, const std::string &name) override {
        const bool wasLocked = removeSyncLock(index);
        const bool isRenamed = playlist_manager::get()->playlist_rename(index, name.c_str(), name.size());
        if (wasLocked) installSyncLock(index);
        return isRenamed;
    }
    void lock(std::size_t index) override { installSyncLock(index); }

    void import(std::size_t index, const std::vector<std::string> &trackIds, std::optional<TextMap> replacing, Imported done) override {
        const service_ptr_t<service_impl_t<ImportNotify>> notify = new service_impl_t<ImportNotify>();
        notify->playlist = {guidOf(index), index};
        for (const std::string &id : trackIds) notify->paths.push_back("tidal://track/" + id);
        notify->replacing = std::move(replacing);
        notify->done = std::move(done);
        pfc::list_t<const char *> paths;
        for (const std::string &path : notify->paths) paths.add_item(path.c_str());
        playlist_incoming_item_filter_v2::get()->process_locations_async(
            paths, playlist_incoming_item_filter_v2::op_flag_no_filter | playlist_incoming_item_filter_v2::op_flag_delay_ui, nullptr, nullptr, nullptr, notify);
    }

private:
    static std::optional<std::size_t> found(t_size index) { return index == SIZE_MAX ? std::nullopt : std::optional<std::size_t>(index); }
};

}

std::shared_ptr<PlaylistHost> makePlaylistHost() { return std::make_shared<SdkPlaylistHost>(); }

JL_COMPONENT_END
