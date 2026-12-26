//
//  FoobarPlaylists.cpp
//  foo_plorg
//

#include "plorg/fb2k/FoobarPlaylists.h"

#include "fb2k/SdkServices.h"

#include <SDK/foobar2000.h>

#include <cstring>
#include <utility>

JL_COMPONENT_BEGIN(plorg)

namespace {

std::optional<size_t> known(size_t index) {
    return index == pfc::infinite_size ? std::nullopt : std::optional(index);
}

void startImport(const std::vector<std::string> &paths, uint32_t flags, process_locations_notify::ptr notify) {
    pfc::list_t<const char *> pointers;
    for (const std::string &path : paths) pointers.add_item(path.c_str());
    playlist_incoming_item_filter_v2::get()->process_locations_async(pointers, flags | playlist_incoming_item_filter_v2::op_flag_delay_ui, nullptr,
                                                                     nullptr, nullptr, notify);
}

// Into a playlist that was just made.
class ImportToStart : public process_locations_notify {
public:
    ImportToStart(size_t index, std::string name, std::shared_ptr<Log> log) : index_(index), name_(std::move(name)), log_(std::move(log)) {}
    void on_completion(metadb_handle_list_cref items) override {
        if (items.get_count() == 0) return;
        playlist_manager::get()->playlist_insert_items(index_, 0, items, pfc::bit_array_false());
        log_->line("Added " + std::to_string(items.get_count()) + " tracks to playlist: " + name_);
    }
    void on_aborted() override { log_->line("Track import aborted for playlist: " + name_); }

private:
    const size_t index_;
    const std::string name_;
    const std::shared_ptr<Log> log_;
};

// The playlist is looked up by its name when the tracks are there: until then
// playlists can be made, removed and moved.
class ImportDropped : public process_locations_notify {
public:
    ImportDropped(std::string name, const FoobarPlaylistsOptions &options) : name_(std::move(name)), log_(options.log), arrived_(options.dropArrived) {}
    void on_completion(metadb_handle_list_cref items) override {
        if (items.get_count() == 0) return log_->line("Drop contained no playable tracks for playlist: " + name_);
        const auto playlists = playlist_manager::get();
        const size_t index = playlists->find_playlist(name_.c_str(), pfc::infinite_size);
        if (index == pfc::infinite_size) return log_->line("Drop target playlist no longer exists: " + name_);
        playlists->playlist_insert_items(index, playlists->playlist_get_item_count(index), items, pfc::bit_array_true());
        log_->line("Added " + std::to_string(items.get_count()) + " dropped tracks to playlist: " + name_);
        if (arrived_) arrived_(name_);
    }
    void on_aborted() override { log_->line("Drop import aborted for playlist: " + name_); }

private:
    const std::string name_;
    const std::shared_ptr<Log> log_;
    const std::function<void(const std::string &)> arrived_;
};

class FoobarPlaylists final : public OrganizerHost {
public:
    explicit FoobarPlaylists(FoobarPlaylistsOptions options) : options_(std::move(options)) {}

    size_t count() override { return playlist_manager::get()->get_playlist_count(); }

    std::string name(size_t index) override {
        pfc::string8 out;
        playlist_manager::get()->playlist_get_name(index, out);
        return out.c_str();
    }

    std::optional<size_t> find(const std::string &name) override {
        return known(playlist_manager::get()->find_playlist(name.c_str(), pfc::infinite_size));
    }

    bool rename(size_t index, const std::string &name) override {
        // A NUL in it ends the name, as in find().
        return playlist_manager::get()->playlist_rename(index, name.c_str(), std::strlen(name.c_str()));
    }

    std::optional<size_t> create(const std::string &name) override {
        return known(playlist_manager::get()->create_playlist(name.c_str(), std::strlen(name.c_str()), pfc::infinite_size));
    }

    void remove(size_t index) override { playlist_manager::get()->remove_playlist(index); }
    std::optional<size_t> active() override { return known(playlist_manager::get()->get_active_playlist()); }
    std::optional<size_t> playing() override {
        return playback_control::get()->is_playing() ? known(playlist_manager::get()->get_playing_playlist()) : std::nullopt;
    }
    void activate(size_t index) override { playlist_manager::get()->set_active_playlist(index); }
    size_t trackCount(size_t index) override { return playlist_manager::get()->playlist_get_item_count(index); }

    std::vector<std::string> stored(const std::vector<std::string> &paths) override { return options_.stored ? options_.stored(paths) : paths; }

    size_t addTracks(size_t index, size_t position, const std::vector<TrackPlace> &tracks, bool select) override {
        metadb_handle_list handles;
        const auto database = metadb::get();
        for (const TrackPlace &track : tracks) {
            metadb_handle_ptr handle;
            database->handle_create(handle, make_playable_location(track.location.c_str(), track.subsong));
            if (handle.is_valid()) handles.add_item(handle);
        }
        insert(index, position, handles, select);
        return handles.get_count();
    }

    void importTracks(size_t index, const std::string &name, const std::vector<std::string> &paths) override {
        startImport(stored(paths), playlist_incoming_item_filter_v2::op_flag_no_filter, fb2k::service_new<ImportToStart>(index, name, options_.log));
    }

    bool importDropped(const std::string &name, const std::vector<std::string> &paths) override {
        std::vector<std::string> places = stored(paths);
        std::erase(places, "");
        if (places.empty() || name.empty()) return false;
        startImport(places, 0, fb2k::service_new<ImportDropped>(name, options_));
        return true;
    }

    size_t copyTracks(size_t from, const std::vector<size_t> &rows, size_t to) override {
        const auto playlists = playlist_manager::get();
        pfc::bit_array_bittable chosen(playlists->playlist_get_item_count(from));
        for (const size_t row : rows) chosen.set(row, true);
        metadb_handle_list handles;
        playlists->playlist_get_items(from, handles, chosen);
        insert(to, playlists->playlist_get_item_count(to), handles, true);
        return handles.get_count();
    }

private:
    static void insert(size_t index, size_t position, const metadb_handle_list &handles, bool select) {
        if (handles.get_count() == 0) return;
        if (select) playlist_manager::get()->playlist_insert_items(index, position, handles, pfc::bit_array_true());
        else playlist_manager::get()->playlist_insert_items(index, position, handles, pfc::bit_array_false());
    }

    const FoobarPlaylistsOptions options_;
};

class FoobarIds final : public PlaylistIds {
public:
    bool available() override { return playlist_manager_v5::tryGet().is_valid(); }

    std::optional<Uuid> at(size_t index) override {
        const auto playlists = playlist_manager_v5::tryGet();
        if (playlists.is_empty() || index >= playlists->get_playlist_count()) return std::nullopt;
        const GUID id = playlists->playlist_get_guid(index);
        return id == pfc::guid_null ? std::nullopt : std::optional(fb2kx::fromGuid(id));
    }

    std::optional<size_t> find(const Uuid &id) override {
        const auto playlists = playlist_manager_v5::tryGet();
        return playlists.is_empty() ? std::nullopt : known(playlists->find_playlist_by_guid(fb2kx::toGuid(id)));
    }
};

class FoobarPlayer final : public PlaylistPlayer {
public:
    bool isPlaying() override { return playback_control::get()->is_playing(); }
    std::optional<size_t> playlist() override { return known(playlist_manager::get()->get_playing_playlist()); }
};

} // namespace

std::shared_ptr<OrganizerHost> makeFoobarPlaylists(FoobarPlaylistsOptions options) {
    return std::make_shared<FoobarPlaylists>(std::move(options));
}

std::shared_ptr<PlaylistIds> makePlaylistIds() {
    return std::make_shared<FoobarIds>();
}

std::shared_ptr<PlaylistPlayer> makePlaylistPlayer() {
    return std::make_shared<FoobarPlayer>();
}

JL_COMPONENT_END
